#include "../Services.h"
#include "DBus.h"
#include "core/SystemState.h"
#include <QDBusServiceWatcher>
#include <QDir>
#include <QProcess>
#include <QSocketNotifier>
#include <QStandardPaths>
#include <pulse/pulseaudio.h>

namespace {
const QString power = "org.freedesktop.UPower";
const QString powerPath = "/org/freedesktop/UPower";
const QString devicePath = powerPath + "/devices/DisplayDevice";
const QString login = "org.freedesktop.login1";

// PipeWire exposes the same subscription API via pipewire-pulse. The callbacks
// run on PulseAudio's thread; UI state is only touched on the Qt thread.
class Audio final : public QObject {
public:
    Audio(SystemState &state, QObject *parent) : QObject(parent), m_state(state)
    {
        connect(&state, &SystemState::adjustRequested, this, [this](bool light, double delta, bool) {
            if (light || !m_loop) return;
            pa_threaded_mainloop_lock(m_loop);
            if (m_context && pa_context_get_state(m_context) == PA_CONTEXT_READY && m_index != PA_INVALID_INDEX) {
                const auto next = qBound(0., double(pa_cvolume_avg(&m_channels)) / PA_VOLUME_NORM + delta/100., 1.);
                pa_cvolume_scale(&m_channels, pa_volume_t(qRound(next * PA_VOLUME_NORM)));
                release(pa_context_set_sink_volume_by_index(m_context, m_index, &m_channels, nullptr, nullptr));
                if (m_muted && delta > 0)
                    release(pa_context_set_sink_mute_by_index(m_context,m_index,0,nullptr,nullptr));
            }
            pa_threaded_mainloop_unlock(m_loop);
        });
        m_loop = pa_threaded_mainloop_new();
        if (!m_loop) return;
        if (pa_threaded_mainloop_start(m_loop) != 0) {
            pa_threaded_mainloop_free(m_loop);
            m_loop = nullptr;
            return;
        }
        open();
    }

    ~Audio() override
    {
        if (!m_loop) return;
        pa_threaded_mainloop_stop(m_loop);
        disconnectServer();
        pa_threaded_mainloop_free(m_loop);
    }

private:
    static void release(pa_operation *op) { if (op) pa_operation_unref(op); }
    void disconnectServer()
    {
        if (!m_context) return;
        pa_context_set_state_callback(m_context,nullptr,nullptr);
        pa_context_disconnect(m_context);
        pa_context_unref(m_context);
        m_context = nullptr;
    }
    void open()
    {
        pa_threaded_mainloop_lock(m_loop);
        disconnectServer();
        m_index = PA_INVALID_INDEX;
        m_context = pa_context_new(pa_threaded_mainloop_get_api(m_loop),"NotchHub");
        if (m_context) {
            pa_context_set_state_callback(m_context, [](pa_context *ctx, void *data) {
                auto *self = static_cast<Audio*>(data);
                const auto state = pa_context_get_state(ctx);
                if (state == PA_CONTEXT_READY) {
                    pa_context_set_subscribe_callback(ctx, [](pa_context *, pa_subscription_event_type_t event,
                                                              uint32_t index, void *data) {
                        auto *audio = static_cast<Audio*>(data);
                        if ((event & PA_SUBSCRIPTION_EVENT_FACILITY_MASK) == PA_SUBSCRIPTION_EVENT_SERVER ||
                            index == audio->m_index) audio->readVolume();
                    }, data);
                    release(pa_context_subscribe(ctx, pa_subscription_mask_t(PA_SUBSCRIPTION_MASK_SERVER |
                            PA_SUBSCRIPTION_MASK_SINK),nullptr,nullptr));
                    self->readVolume();
                } else if (state == PA_CONTEXT_FAILED || state == PA_CONTEXT_TERMINATED) {
                    QMetaObject::invokeMethod(self, [self] {
                        QTimer::singleShot(30000,self,&Audio::open);
                    },Qt::QueuedConnection);
                }
            },this);
            pa_context_connect(m_context,nullptr,PA_CONTEXT_NOAUTOSPAWN,nullptr);
        }
        pa_threaded_mainloop_unlock(m_loop);
    }
    void readVolume()
    {
        release(pa_context_get_sink_info_by_name(m_context, "@DEFAULT_SINK@", [](pa_context *,
                const pa_sink_info *sink, int eol, void *data) {
            if (eol || !sink) return;
            auto *self = static_cast<Audio*>(data);
            self->m_index = sink->index;
            self->m_channels = sink->volume;
            self->m_muted = sink->mute;
            const int percent = qRound(pa_cvolume_avg(&sink->volume)*100.0/PA_VOLUME_NORM);
            QMetaObject::invokeMethod(self, [self,percent,muted = self->m_muted] {
                self->m_state.volume(percent,muted);
            },Qt::QueuedConnection);
        }, this));
    }
    SystemState &m_state;
    pa_threaded_mainloop *m_loop = nullptr;
    pa_context *m_context = nullptr;
    uint32_t m_index = PA_INVALID_INDEX;
    pa_cvolume m_channels{};
    bool m_muted = false;
};

class Monitors final : public QObject {
    Q_OBJECT
public:
    Monitors(SystemState &state, QObject *parent) : QObject(parent), m_state(state)
    {
        for (auto object : {powerPath,devicePath})
            m_bus.connect(power,object,Bus::properties,"PropertiesChanged",this,
                          SLOT(powerChanged(QString,QVariantMap,QStringList)));
        m_bus.connect(login, "/org/freedesktop/login1", login + ".Manager", "PrepareForSleep", this, SLOT(sleeping(bool)));
        auto *watcher = new QDBusServiceWatcher(power,m_bus,QDBusServiceWatcher::WatchForRegistration,this);
        connect(watcher,&QDBusServiceWatcher::serviceRegistered,this,&Monitors::refreshPower);
        refreshPower();
        const QDir devices("/sys/class/backlight");
        for (const auto &name : devices.entryList(QDir::Dirs | QDir::NoDotAndDotDot)) {
            const auto path = devices.filePath(name);
            QFile maximum(path + "/max_brightness");
            if (!maximum.open(QIODevice::ReadOnly)) continue;
            const int max = maximum.readAll().trimmed().toInt();
            if (max <= 0) continue;
            auto *value = new QFile(path + "/brightness",this);
            if (!value->open(QIODevice::ReadOnly)) continue;
            auto read = [this,value,max] {
                if (value->seek(0))
                    m_state.brightness(qRound(100.0 * value->readAll().trimmed().toInt() / max));
            };
            if (!m_hasLight) {
                read();
                auto *notifier = new QSocketNotifier(value->handle(),QSocketNotifier::Exception,this);
                connect(notifier,&QSocketNotifier::activated,this,read);
            }
            const bool primary = !m_hasLight;
            m_hasLight = true;
            connect(&state,&SystemState::adjustRequested,this,[this,name,primary,read](bool light,double delta,bool all) {
                if (!light || (!primary && !all)) return;
                const auto utility = QStandardPaths::findExecutable("brightnessctl");
                if (utility.isEmpty()) return;
                auto *proc = new QProcess(this);
                connect(proc,&QProcess::finished,proc,[proc,read] { read(); proc->deleteLater(); });
                connect(proc,&QProcess::errorOccurred,proc,&QObject::deleteLater);
                const auto step = QString::number(qMax(1, qRound(qAbs(delta)))) + "%";
                proc->start(utility, {"-q","-d", name, "set", delta > 0 ? "+" + step : step + "-"});
            });
        }
    }
private slots:
    void sleeping(bool asleep)
    {
        if (asleep) return;
        refreshPower();
        emit m_state.resumed();
    }
    void powerChanged(const QString &interface, const QVariantMap &values, const QStringList &invalid)
    {
        if (!invalid.isEmpty()) { refreshPower(); return; }
        if (interface == power && values.contains("OnBattery"))
            m_onBattery = values["OnBattery"].toBool();
        if (interface == power + ".Device" && values.contains("Percentage"))
            m_percent = qRound(values["Percentage"].toDouble());
        if (m_onBattery >= 0)
            m_state.power(m_onBattery,m_percent);
    }
private:
    void refreshPower()
    {
        for (auto object : {powerPath, devicePath}) {
            const QString interface = object == powerPath ? power : power + ".Device";
            auto call = QDBusMessage::createMethodCall(power,object,Bus::properties,"GetAll");
            call << interface;
            Bus::query<QVariantMap>(this, m_bus, call, [this,interface](const auto &values) {
                powerChanged(interface,values,{});
            });
        }
    }
    QDBusConnection m_bus = QDBusConnection::systemBus();
    SystemState &m_state;
    int m_onBattery = -1, m_percent = -1;
    bool m_hasLight = false;
};
}

void Platform::attachSystem(SystemState &state, QWindow *window, QObject *parent)
{
    Q_UNUSED(window)
    new Audio(state,parent);
    new Monitors(state,parent);
}
#include "System.moc"
