#include "Widgets.h"
#include "storage/Profile.h"
#include <QClipboard>
#include <QDateTime>
#include <QDesktopServices>
#include <QFutureWatcher>
#include <QGuiApplication>
#include <QMimeData>
#include <QProcess>
#include <QStandardPaths>
#include <QUrl>
#include <QtConcurrent/QtConcurrentRun>
#ifdef Q_OS_LINUX
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCall>
#endif

#ifdef Q_OS_WIN
QString calendarEvents(QDate day);
#else
static QString calendarEvents(QDate day)
{
    const auto khal = QStandardPaths::findExecutable("khal");
    if (khal.isEmpty()) return {};
    QProcess process;
    process.start(khal,{"list","--day-format","","--format","{start-time}  {title}",day.toString(Qt::ISODate),"1d"});
    if (!process.waitForFinished(4500) || process.exitCode()) return {};
    const auto result = QString::fromUtf8(process.readAllStandardOutput()).trimmed();
    return result.isEmpty() ? QStringLiteral("") : result;
}
#endif

Widgets::Widgets(Profile &profile) : m_profile(profile)
{
    m_tick.setTimerType(Qt::PreciseTimer);
    m_tick.setSingleShot(true);
    connect(&m_tick,&QTimer::timeout,this,[this] { update(QDateTime::currentMSecsSinceEpoch()); });
}

void Widgets::enableClipboard()
{
    auto *clipboard = QGuiApplication::clipboard();
    connect(clipboard,&QClipboard::dataChanged,this,[this,clipboard] {
        if (!m_profile.enabled("widget_clipboard")) return;
        auto *data = clipboard->mimeData();
        if (!data || !data->hasText() || data->hasUrls() || data->hasFormat("application/x-keepassxc")
            || data->hasFormat("x-kde-passwordManagerHint") || data->hasFormat("application/x-secret")
            || data->hasFormat("application/x-qt-windows-mime;value=\"ExcludeClipboardContentFromMonitorProcessing\""))
            return;
        auto text = data->text();
        if (text.trimmed().isEmpty() || text.size() > 32768) return;
        m_history.removeAll(text);
        m_history.prepend(text);
        if (m_history.size() > 20) m_history.removeLast();
        emit historyChanged();
    });
    connect(&m_profile,&Profile::changed,this,[this] {
        if (!m_profile.enabled("widget_clipboard")) clearHistory();
    });
}

void Widgets::copyHistory(int index)
{
    if (index >= 0 && index < m_history.size())
        QGuiApplication::clipboard()->setText(m_history.at(index));
}

void Widgets::clearHistory()
{
    m_history.clear();
    emit historyChanged();
}

void Widgets::startTimer(int seconds)
{
    if (seconds <= 0 || seconds >= 86400) return;
    auto now = QDateTime::currentMSecsSinceEpoch();
    m_timers.prepend({now+seconds*1000,seconds*1000});
    update(now);
}

void Widgets::toggle(int index)
{
    if (index < 0 || index >= m_timers.size()) return;
    auto &timer = m_timers[index];
    auto now = QDateTime::currentMSecsSinceEpoch();
    if (timer.deadline) {
        timer.remaining = timer.deadline-now;
        timer.deadline = 0;
    } else timer.deadline = now+timer.remaining;
    update(now);
}

void Widgets::cancel(int index)
{
    if (index < 0 || index >= m_timers.size()) return;
    m_timers.removeAt(index);
    update(QDateTime::currentMSecsSinceEpoch());
}

void Widgets::update(qint64 now)
{
    m_tick.stop();
    int delay = 1001;
    for (auto &timer : m_timers) {
        if (!timer.deadline) continue;
        timer.remaining = timer.deadline-now;
        if (timer.remaining > 0) delay = qMin(delay,int((timer.remaining-1)%1000)+1);
    }
    const auto expired = m_timers.removeIf([](const Countdown &t) { return t.remaining <= 0; });
    if (delay <= 1000) m_tick.start(delay);
    emit timersChanged();
    if (expired) emit finished();
}

QVariantList Widgets::timers() const
{
    QVariantList result;
    for (const auto &timer : m_timers) {
        const auto secs = (timer.remaining+999)/1000;
        const auto time = QTime(0,0).addSecs(int(secs)).toString(secs >= 3600 ? "hh:mm:ss" : "mm:ss");
        result.append(QVariantMap{{"time",time}, {"running",timer.deadline != 0}});
    }
    return result;
}

void Widgets::screenshot()
{
#ifdef Q_OS_WIN
    QDesktopServices::openUrl(QUrl("ms-screenclip:"));
#elif defined(Q_OS_LINUX)
    auto call = QDBusMessage::createMethodCall("org.freedesktop.portal.Desktop",
                    "/org/freedesktop/portal/desktop","org.freedesktop.portal.Screenshot","Screenshot");
    call << QString{} << QVariantMap{{"interactive",true}};
    QDBusConnection::sessionBus().asyncCall(call);
#endif
}

void Widgets::openDownloads()
{
    QDesktopServices::openUrl(QUrl::fromLocalFile(QStandardPaths::writableLocation(QStandardPaths::DownloadLocation)));
}

void Widgets::loadDay(QDate day)
{
    if (!day.isValid() || !m_profile.enabled("widget_calendar")) return;
    auto *watcher = new QFutureWatcher<QString>(this);
    connect(watcher,&QFutureWatcherBase::finished,this,[this,watcher,current=++m_serial] {
        watcher->deleteLater();
        if (m_serial != current) return;
        m_agenda = watcher->result();
        m_calendar = !m_agenda.isNull();
        emit agendaChanged();
    });
    watcher->setFuture(QtConcurrent::run(calendarEvents,day));
}
