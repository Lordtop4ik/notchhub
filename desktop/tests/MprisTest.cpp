#include "platform/Services.h"
#include "core/Media.h"
#include "core/Artwork.h"
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QtTest>

class FakePlayer final : public QObject {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.mpris.MediaPlayer2.Player")
    Q_PROPERTY(QVariantMap Metadata READ metadata)
    Q_PROPERTY(QString PlaybackStatus READ status)
    Q_PROPERTY(bool CanSeek READ seekable)
    Q_PROPERTY(qlonglong Position READ position)
public:
    bool seekable() const { return true; }
    QString status() const { return "Playing"; }
    qlonglong position() const { return 8000000; }
    QVariantMap metadata() const
    {
        return {{"xesam:title",title}, {"xesam:artist",QStringList{"Artist"}},
                {"mpris:trackid",QVariant::fromValue(QDBusObjectPath("/track/1"))},
                {"mpris:length",120000000LL}};
    }
    QString title = "Track A";
    qlonglong lastPosition = -1;
    QString lastId;
public slots:
    void SetPosition(QDBusObjectPath id, qlonglong newPosition)
    {
        lastPosition = newPosition;
        lastId = id.path();
    }
};

class MprisTest : public QObject {
    Q_OBJECT
private slots:
    void lifecycle()
    {
        Artwork art;
        Media media(&art);
        Platform::attachMedia(media, &media);
        FakePlayer fake;
        auto bus = QDBusConnection::sessionBus();
        const QString path = "/org/mpris/MediaPlayer2", name = "org.mpris.MediaPlayer2.NotchTest";
        QVERIFY(bus.registerObject(path,&fake,QDBusConnection::ExportAllProperties|QDBusConnection::ExportAllSlots));
        QTest::qWait(100);
        QVERIFY(bus.registerService(name));
        QTRY_COMPARE_WITH_TIMEOUT(media.track()["owner"].toString(), name, 2000);
        QCOMPARE(media.track()["artist"], "Artist");
        QCOMPARE(media.track()["title"], "Track A");
        QVERIFY(media.position() >= 8000);
        media.control("seek",0.5);
        QTRY_COMPARE(fake.lastPosition, 60000000LL);
        QCOMPARE(fake.lastId, "/track/1");
        fake.title = "Track B";
        auto signal = QDBusMessage::createSignal(path,"org.freedesktop.DBus.Properties","PropertiesChanged");
        signal << "org.mpris.MediaPlayer2.Player" << QVariantMap{{"Metadata",fake.metadata()}} << QStringList();
        QVERIFY(bus.send(signal));
        QTRY_COMPARE(media.track()["title"], "Track B");
        fake.title = "Track after suspend";
        media.refreshRequested();
        QTRY_COMPARE(media.track()["title"], "Track after suspend");
        QVERIFY(bus.unregisterService(name));
        QTRY_VERIFY(!media.live());
    }
};
QTEST_GUILESS_MAIN(MprisTest)
#include "MprisTest.moc"
