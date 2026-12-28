#include "core/SystemState.h"
#include "platform/Services.h"
#include "storage/Profile.h"
#include <QDBusConnection>
#include <QDBusMessage>
#include <QProcess>
#include <QtTest>

class Supply final : public QObject {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.UPower")
    Q_PROPERTY(bool OnBattery MEMBER discharging)
public:
    bool discharging = false;
};

class Battery final : public QObject {
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "org.freedesktop.UPower.Device")
    Q_PROPERTY(double Percentage MEMBER percent)
public:
    double percent = 72.3;
};

class PowerTest final : public QObject {
    Q_OBJECT
    QProcess daemon;
    QTemporaryDir tmp;
private slots:
    void initTestCase()
    {
        // Never register test services on the user's session or system bus.
        QVERIFY(tmp.isValid());
        daemon.start("dbus-daemon",{"--session","--nofork","--print-address=1"});
        QVERIFY(daemon.waitForReadyRead(3000));
        const auto address = daemon.readLine().trimmed();
        QVERIFY(!address.isEmpty());
        qputenv("DBUS_SYSTEM_BUS_ADDRESS",address);
        qputenv("PULSE_SERVER",("unix:" + tmp.filePath("no-audio")).toUtf8());
    }

    void unplugAndWake()
    {
        const auto name = QStringLiteral("org.freedesktop.UPower");
        const auto path = QStringLiteral("/org/freedesktop/UPower");
        auto bus = QDBusConnection::connectToBus(qEnvironmentVariable("DBUS_SYSTEM_BUS_ADDRESS"),"test-power");
        Supply supply;
        Battery battery;
        QVERIFY(bus.registerObject(path,&supply,QDBusConnection::ExportAllProperties));
        QVERIFY(bus.registerObject(path+"/devices/DisplayDevice",&battery,QDBusConnection::ExportAllProperties));
        QVERIFY(bus.registerService(name));
        QVERIFY(bus.registerService("org.freedesktop.login1"));
        Profile profile({tmp.path(),{},{}});
        SystemState state(&profile);
        QObject services;
        Platform::attachSystem(state,nullptr,&services);
        QTRY_COMPARE(state.charge(),72);
        QVERIFY(!state.onBattery());
        QVERIFY(state.hud().isEmpty());

        supply.discharging = true;
        auto changed = QDBusMessage::createSignal(path,"org.freedesktop.DBus.Properties","PropertiesChanged");
        changed << name << QVariantMap{{"OnBattery",true}} << QStringList();
        QVERIFY(bus.send(changed));
        QTRY_VERIFY(state.onBattery());
        QCOMPARE(state.hud()["kind"],"battery");

        QSignalSpy resumed(&state,&SystemState::resumed);
        const auto sleep = [](bool entering) {
            auto message = QDBusMessage::createSignal("/org/freedesktop/login1","org.freedesktop.login1.Manager","PrepareForSleep");
            message << entering;
            return message;
        };
        QVERIFY(bus.send(sleep(true)));
        // The power cable was connected during suspension without a signal.
        supply.discharging = false;
        battery.percent = 81.8;
        QVERIFY(bus.send(sleep(false)));
        QTRY_COMPARE(resumed.count(),1);
        QTRY_VERIFY(!state.onBattery());
        QTRY_COMPARE(state.charge(),82);
    }

    void cleanupTestCase()
    {
        QDBusConnection::disconnectFromBus("test-power");
        daemon.terminate();
        daemon.waitForFinished(2000);
    }
};

QTEST_GUILESS_MAIN(PowerTest)
#include "PowerTest.moc"
