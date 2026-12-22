#include "../Services.h"
#include "core/Media.h"
#include <QDir>
#include <QFileInfo>
#include <QThread>
#include <QSet>
#include <windows.h>
#include <appmodel.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Media.Control.h>
#include <winrt/Windows.Storage.Streams.h>
#include <map>
#include <mutex>

namespace {
using namespace winrt::Windows::Media::Control;
using namespace winrt::Windows::Storage::Streams;
using Manager = GlobalSystemMediaTransportControlsSessionManager;
using Session = GlobalSystemMediaTransportControlsSession;
using Status = GlobalSystemMediaTransportControlsSessionPlaybackStatus;

QString text(const winrt::hstring &value)
{
    return QString::fromWCharArray(value.c_str(), int(value.size()));
}

// Only act on an existing, visible window of the requested media source.
// Unpackaged players can report their executable name instead of an AUMID.
BOOL CALLBACK bringPlayerForward(HWND window, LPARAM data)
{
    if (!IsWindowVisible(window) || GetWindow(window,GW_OWNER) ||
        (GetWindowLongPtrW(window,GWL_EXSTYLE) & WS_EX_TOOLWINDOW)) return TRUE;
    DWORD pid = 0;
    GetWindowThreadProcessId(window,&pid);
    if (!pid || pid == GetCurrentProcessId()) return TRUE;
    const auto &source = *reinterpret_cast<const QString *>(data);
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,pid);
    if (!process) return TRUE;
    wchar_t buffer[1024];
    UINT32 length = std::size(buffer);
    bool match = GetApplicationUserModelId(process,&length,buffer) == ERROR_SUCCESS &&
                 source == QString::fromWCharArray(buffer);
    if (!match && source.endsWith(".exe",Qt::CaseInsensitive)) {
        DWORD size = std::size(buffer);
        if (QueryFullProcessImageNameW(process,0,buffer,&size)) {
            const auto path = QDir::fromNativeSeparators(QString::fromWCharArray(buffer,int(size)));
            match = source.compare(QFileInfo(path).fileName(),Qt::CaseInsensitive) == 0;
        }
    }
    CloseHandle(process);
    if (!match) return TRUE;
    if (IsIconic(window)) ShowWindowAsync(window,SW_RESTORE);
    SetForegroundWindow(window);
    return FALSE;
}

// A single MTA thread owns WinRT proxies, pending .get() calls and event
// revokers. System callbacks only post work to that thread.
class Dispatcher {
public:
    explicit Dispatcher(QObject *worker) : m_worker(worker) {}
    void post(const std::function<void()> &work)
    {
        std::lock_guard lock(m_mutex);
        if (m_worker) QMetaObject::invokeMethod(m_worker,work,Qt::QueuedConnection);
    }
    void close()
    {
        std::lock_guard lock(m_mutex);
        m_worker = nullptr;
    }
private:
    std::mutex m_mutex;
    QObject *m_worker;
};

QByteArray thumbnail(const IRandomAccessStreamReference &ref)
{
    if (!ref) return {};
    try {
        auto stream = ref.OpenReadAsync().get();
        if (!stream || !stream.Size() || stream.Size() > 8*1024*1024) return {};
        DataReader reader(stream);
        const auto count = reader.LoadAsync(uint32_t(stream.Size())).get();
        QByteArray data(count,Qt::Uninitialized);
        auto *begin = reinterpret_cast<uint8_t*>(data.data());
        reader.ReadBytes(winrt::array_view<uint8_t>(begin,begin+count));
        return data;
    } catch (const winrt::hresult_error &) {
        return {};
    }
}

struct Observed {
    Session session{nullptr};
    Session::MediaPropertiesChanged_revoker meta;
    Session::PlaybackInfoChanged_revoker playback;
    Session::TimelinePropertiesChanged_revoker timeline;
    Track value;
};

class Sessions final : public QObject {
public:
    explicit Sessions(Media &media) : m_media(media), m_dispatch(std::make_shared<Dispatcher>(this))
    {
        connect(&media,&Media::command,this,&Sessions::command,Qt::QueuedConnection);
        connect(&media,&Media::refreshRequested,this,[this] {
            updateSessions();
            for (const auto &[owner,entry] : m_observed) refresh(owner,true);
        },Qt::QueuedConnection);
    }
    ~Sessions() override { m_dispatch->close(); }

    void start()
    {
        m_manager = Manager::RequestAsync().get();
        if (!m_manager) return;
        auto notify = [dispatch=m_dispatch,this](auto &&,auto &&) {
            dispatch->post([this] { updateSessions(); });
        };
        m_changed = m_manager.SessionsChanged(winrt::auto_revoke,notify);
        m_focus = m_manager.CurrentSessionChanged(winrt::auto_revoke,notify);
        updateSessions();
    }
private:
    void updateSessions()
    {
        if (!m_manager) return;
        try {
            QSet<QString> active;
            for (const auto &session : m_manager.GetSessions()) {
                const auto owner = text(session.SourceAppUserModelId()) + ":" +
                    QString::number(quintptr(winrt::get_abi(session)),16);
                active.insert(owner);
                if (m_observed.contains(owner)) continue;
                auto &entry = m_observed[owner];
                entry.session = session;
                entry.value.owner = owner;
                auto handler = [this,owner,dispatch=m_dispatch](bool meta) {
                    return [this,owner,dispatch,meta](auto &&,auto &&) {
                        dispatch->post([this,owner,meta] { refresh(owner,meta); });
                    };
                };
                entry.meta = session.MediaPropertiesChanged(winrt::auto_revoke,handler(true));
                entry.playback = session.PlaybackInfoChanged(winrt::auto_revoke,handler(false));
                entry.timeline = session.TimelinePropertiesChanged(winrt::auto_revoke,handler(false));
                refresh(owner,true);
            }
            for (auto i=m_observed.begin(); i!=m_observed.end();) {
                if (active.contains(i->first)) { ++i; continue; }
                removePlayer(i->first);
                i=m_observed.erase(i);
            }
        } catch (const winrt::hresult_error &) {
            // A session can disappear while Windows enumerates players.
        }
    }

    void removePlayer(QString owner)
    {
        QMetaObject::invokeMethod(&m_media,[&media=m_media,owner] { media.remove(owner); },Qt::QueuedConnection);
    }

    void refresh(const QString &owner, bool metadata)
    {
        const auto it = m_observed.find(owner);
        if (it == m_observed.end()) return;
        auto &entry = it->second;
        auto &t = entry.value;
        try {
            const auto info = entry.session.GetPlaybackInfo();
            if (!info || (info.PlaybackStatus() != Status::Playing && info.PlaybackStatus() != Status::Paused)) {
                removePlayer(owner);
                return;
            }
            t.playing = info.PlaybackStatus() == Status::Playing;
            const auto buttons = info.Controls();
            t.canToggle = buttons && (buttons.IsPlayPauseToggleEnabled() ||
                          (t.playing ? buttons.IsPauseEnabled() : buttons.IsPlayEnabled()));
            t.canPrevious = buttons && buttons.IsPreviousEnabled();
            t.canNext = buttons && buttons.IsNextEnabled();
            t.canSeek = buttons && buttons.IsPlaybackPositionEnabled();
            if (const auto line = entry.session.GetTimelineProperties()) {
                t.positionMs = line.Position().count()/10000;
                t.durationMs = line.EndTime().count()/10000;
            } else {
                t.positionMs = t.durationMs = 0;
                t.canSeek = false;
            }
            if (metadata || t.id.isEmpty()) {
                const auto props = entry.session.TryGetMediaPropertiesAsync().get();
                if (!props) { t.id.clear(); removePlayer(owner); return; }
                t.title = text(props.Title());
                t.artist = text(props.Artist());
                t.album = text(props.AlbumTitle());
                t.id = t.album + "/" + QString::number(props.TrackNumber()) + "/" + t.title;
                t.image = thumbnail(props.Thumbnail());
            }
            QMetaObject::invokeMethod(&m_media,[&media=m_media,track=t] { media.update(track); },
                                      Qt::QueuedConnection);
        } catch (const winrt::hresult_error &) {
            removePlayer(owner);
        }
    }

    void command(const QString &owner, const QString &id, const QString &action, qint64 ms)
    {
        const auto i = m_observed.find(owner);
        if (i == m_observed.end() || i->second.value.id != id) return;
        const auto &s = i->second.session;
        try {
            if (action == "raise") {
                const auto source = text(s.SourceAppUserModelId());
                if (!source.isEmpty()) EnumWindows(bringPlayerForward,reinterpret_cast<LPARAM>(&source));
            } else if (action == "next") s.TrySkipNextAsync().get();
            else if (action == "previous") s.TrySkipPreviousAsync().get();
            else if (action == "seek") s.TryChangePlaybackPositionAsync(ms*10000).get();
            else if (action == "toggle") {
                const auto info = s.GetPlaybackInfo();
                if (!info) return;
                const auto controls = info.Controls();
                if (!controls) return;
                if (controls.IsPlayPauseToggleEnabled()) s.TryTogglePlayPauseAsync().get();
                else if (info.PlaybackStatus() == Status::Playing && controls.IsPauseEnabled()) s.TryPauseAsync().get();
                else if (info.PlaybackStatus() == Status::Paused && controls.IsPlayEnabled()) s.TryPlayAsync().get();
            }
        } catch (const winrt::hresult_error &) {
            updateSessions();
        }
    }
    Media &m_media;
    std::shared_ptr<Dispatcher> m_dispatch;
    Manager m_manager{nullptr};
    Manager::SessionsChanged_revoker m_changed;
    Manager::CurrentSessionChanged_revoker m_focus;
    std::map<QString,Observed> m_observed;
};

class SessionThread final : public QThread {
public:
    SessionThread(Media &media, QObject *parent) : QThread(parent),m_media(media) {}
    ~SessionThread() override { requestInterruption(); quit(); wait(); }
    void run() override
    {
        try {
            winrt::init_apartment();
            {
                Sessions sessions(m_media);
                sessions.start();
                if (!isInterruptionRequested()) exec();
            }
            winrt::uninit_apartment();
        } catch (const winrt::hresult_error &) {
            // Older Windows builds may not expose global media sessions.
        }
    }
private:
    Media &m_media;
};
}

void Platform::attachMedia(Media &media, QObject *parent)
{
    (new SessionThread(media,parent))->start();
}
