#include "../Services.h"
#include "DBus.h"
#include "core/Media.h"
#include <QDBusArgument>
#include <QDBusServiceWatcher>

namespace {
const QString player = "org.mpris.MediaPlayer2.Player";
const QString path = "/org/mpris/MediaPlayer2";
const QString prefix = "org.mpris.MediaPlayer2.";

class Player final : public QObject {
    Q_OBJECT
public:
    Player(Media &media, QString name, QObject *parent)
        : QObject(parent), m_media(media), m_name(std::move(name))
    {
        m_bus.connect(m_name, path, Bus::properties, "PropertiesChanged", this,
                      SLOT(propertiesChanged(QString,QVariantMap,QStringList)));
        m_bus.connect(m_name, path, player, "Seeked", this, SLOT(seeked(qlonglong)));
        connect(&media, &Media::command, this, &Player::command);
        connect(&media, &Media::refreshRequested, this, &Player::refresh);
        refresh();
    }
    void refresh()
    {
        // Do not merge a position notification into the previous track while
        // its replacement is still being fetched.
        m_values.clear();
        auto call = QDBusMessage::createMethodCall(m_name, path, Bus::properties, "GetAll");
        call << player;
        Bus::query<QVariantMap>(this, m_bus, call, [this, sequence = ++m_sequence](const auto &values) {
            if (sequence != m_sequence) return;
            m_values = values;
            publish();
        });
    }

private slots:
    void propertiesChanged(const QString &interface, const QVariantMap &values, const QStringList &invalid)
    {
        if (interface != player) return;
        if (m_values.isEmpty() || !invalid.isEmpty() ||
            ((values.contains("Metadata") || values.contains("PlaybackStatus")) && !values.contains("Position"))) {
            refresh();
            return;
        }
        ++m_sequence;
        if (!values.contains("Position") && m_clock.isValid() && m_values["PlaybackStatus"] == "Playing")
            m_values["Position"] = m_values["Position"].toLongLong() + m_clock.elapsed()*1000;
        m_values.insert(values);
        publish();
    }

    void seeked(qlonglong us)
    {
        if (m_values.isEmpty()) { refresh(); return; }
        m_values["Position"] = us;
        publish();
    }

private:
    void publish()
    {
        m_clock.start();
        const auto status = m_values.value("PlaybackStatus").toString();
        if (status != "Playing" && status != "Paused") {
            m_media.remove(m_name);
            return;
        }
        const auto value = m_values.value("Metadata");
        const auto meta = value.canConvert<QVariantMap>() ? value.toMap() : qdbus_cast<QVariantMap>(value);
        Track t;
        t.owner = m_name;
        t.title = meta.value("xesam:title").toString();
        t.artist = meta.value("xesam:artist").toStringList().join(", ");
        t.album = meta.value("xesam:album").toString();
        t.id = meta.value("mpris:trackid").value<QDBusObjectPath>().path();
        t.artwork = QUrl(meta.value("mpris:artUrl").toString());
        t.durationMs = meta.value("mpris:length").toLongLong()/1000;
        t.positionMs = m_values.value("Position").toLongLong()/1000;
        t.playing = status == "Playing";
        const bool control = m_values.value("CanControl", true).toBool();
        t.canToggle = control && m_values.value(t.playing ? "CanPause" : "CanPlay", true).toBool();
        t.canPrevious = control && m_values.value("CanGoPrevious", true).toBool();
        t.canNext = control && m_values.value("CanGoNext", true).toBool();
        t.canSeek = control && m_values.value("CanSeek").toBool() && !t.id.isEmpty();
        m_media.update(std::move(t));
    }

    void command(const QString &name, const QString &id, const QString &action, qint64 ms)
    {
        if (m_name != name) return;
        static const QMap<QString, QString> methods{{"toggle","PlayPause"}, {"previous","Previous"},
            {"next","Next"}, {"raise","Raise"}, {"seek","SetPosition"}};
        if (!methods.contains(action)) return;
        auto call = QDBusMessage::createMethodCall(name, path, action == "raise" ?
                    QString("org.mpris.MediaPlayer2") : player, methods[action]);
        if (action == "seek") call << QVariant::fromValue(QDBusObjectPath(id)) << ms*1000;
        m_bus.asyncCall(call, 3000);
    }

    Media &m_media;
    QString m_name;
    QDBusConnection m_bus = QDBusConnection::sessionBus();
    QVariantMap m_values;
    QElapsedTimer m_clock;
    quint64 m_sequence = 0;
};

class Players final : public QObject {
public:
    Players(Media &media, QObject *parent) : QObject(parent), m_media(media)
    {
        auto bus = QDBusConnection::sessionBus();
        auto *watcher = new QDBusServiceWatcher("org.mpris.MediaPlayer2*", bus, QDBusServiceWatcher::WatchForOwnerChange, this);
        connect(watcher, &QDBusServiceWatcher::serviceOwnerChanged, this,
                [this](const QString &name, const QString &, const QString &next) {
            delete m_players.take(name);
            m_media.remove(name);
            if (!next.isEmpty()) add(name);
        });
        auto call = QDBusMessage::createMethodCall("org.freedesktop.DBus", "/org/freedesktop/DBus",
                                                    "org.freedesktop.DBus", "ListNames");
        Bus::query<QStringList>(this, bus, call, [this](const auto &names) {
            for (const auto &name : names) add(name);
        });
    }
private:
    void add(const QString &name)
    {
        if (name.startsWith(prefix) && !m_players.contains(name))
            m_players.insert(name,new Player(m_media,name,this));
    }
    Media &m_media;
    QMap<QString,Player*> m_players;
};
}

void Platform::attachMedia(Media &media, QObject *parent)
{
    new Players(media,parent);
}
#include "Mpris.moc"
