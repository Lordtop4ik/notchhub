#include "storage/Profile.h"
#include "platform/Startup.h"
#include <QtTest>

class ProfileTest : public QObject {
    Q_OBJECT
private slots:
    void fullscreenPreference()
    {
        QTemporaryDir tmp;
        QVERIFY(tmp.isValid());
        const Paths paths{tmp.path(),{},{}};
        Profile profile(paths);
        QVERIFY(!profile.enabled("hide_in_fullscreen"));
        QVERIFY(profile.setValue("hide_in_fullscreen",true));
        QVERIFY(Profile(paths).enabled("hide_in_fullscreen"));
        QVERIFY(profile.setValue("hide_in_fullscreen",false));
        QVERIFY(!Profile(paths).enabled("hide_in_fullscreen"));
    }

#ifdef Q_OS_LINUX
    void portableAutostart()
    {
        QTemporaryDir tmp;
        QVERIFY(tmp.isValid());
        const auto config = qgetenv("XDG_CONFIG_HOME");
        const auto image = qgetenv("NOTCHHUB_APPIMAGE");
        const auto restore = qScopeGuard([&] {
            if (config.isNull()) qunsetenv("XDG_CONFIG_HOME");
            else qputenv("XDG_CONFIG_HOME",config);
            if (image.isNull()) qunsetenv("NOTCHHUB_APPIMAGE");
            else qputenv("NOTCHHUB_APPIMAGE",image);
        });
        qputenv("XDG_CONFIG_HOME",tmp.path().toUtf8());
        qputenv("NOTCHHUB_APPIMAGE","/home/test/My Apps/NotchHub.AppImage");
        QVERIFY(Platform::setStartup(true));
        QFile entry(tmp.filePath("autostart/local.notchhub.NotchHub.desktop"));
        QVERIFY(entry.open(QFile::ReadOnly));
        QVERIFY(entry.readAll().contains("Exec=\"/home/test/My Apps/NotchHub.AppImage\"\n"));
    }

    void autostartDoesNotReplaceLegacy()
    {
        QTemporaryDir tmp;
        QVERIFY(tmp.isValid());
        const auto oldConfig = qgetenv("XDG_CONFIG_HOME");
        qputenv("XDG_CONFIG_HOME",tmp.path().toUtf8());
        const auto restore = qScopeGuard([&] {
            if (oldConfig.isNull()) qunsetenv("XDG_CONFIG_HOME");
            else qputenv("XDG_CONFIG_HOME",oldConfig);
        });
        QCOMPARE(QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation),tmp.path());
        QVERIFY(QDir().mkpath(tmp.filePath("autostart")));
        QFile legacy(tmp.filePath("autostart/notchhub.desktop"));
        QVERIFY(legacy.open(QFile::WriteOnly));
        const QByteArray original("[Desktop Entry]\nType=Application\nExec=notchhub\n");
        QCOMPARE(legacy.write(original),original.size());
        legacy.close();
        QVERIFY(Platform::legacyStartsAtLogin());
        QVERIFY(!Platform::startsAtLogin());
        QVERIFY(Platform::setStartup(true));
        QVERIFY(Platform::startsAtLogin());
        QVERIFY(Platform::setStartup(false));
        QVERIFY(!Platform::startsAtLogin());
        QVERIFY(legacy.open(QFile::ReadOnly));
        QCOMPARE(legacy.readAll(),original);
    }
#endif

    void importOnlyOnce()
    {
        QTemporaryDir tmp;
        Paths p{tmp.filePath("new"), tmp.filePath("legacy"), {}};
        auto settings = p.legacyConfig + "/settings.json";
        QVERIFY(Json::save(settings, QJsonDocument(QJsonObject{
            {"language","ru"}, {"analytics",false}, {"crashes",false}, {"width_offset", -200},
            {"live_timer","ignore"}, {"widget_notes",true}, {"player_style","vinyl"}})));
        auto notes = p.legacyConfig + "/notes.json";
        QVERIFY(Json::save(notes, QJsonDocument(QJsonArray{QJsonObject{{"text","Привет"}, {"bold",true}}})));
        QVERIFY(Json::save(p.legacyConfig+"/tasks.json", QJsonDocument(QJsonArray{QJsonObject{{"title","Test"}, {"done",true}}})));
        Profile profile(p);
        QCOMPARE(profile.values()["language"], "ru");
        QCOMPARE(profile.values()["player_style"], "vinyl");
        QVERIFY(!profile.enabled("analytics"));
        QVERIFY(profile.enabled("widget_notes"));
        QVERIFY(profile.enabled("live_timer"));
        QCOMPARE(profile.values()["width_offset"].toInt(), -60);
        QCOMPARE(profile.notes().size(), 1);
        QVERIFY(profile.notes().at(0).toMap()["bold"].toBool());
        profile.editNote(0, "text", "Hello");
        profile.toggleTask(0);
        QVERIFY(profile.setValue("language", "en"));
        Profile reopened(p);
        QCOMPARE(reopened.values()["language"], "en");
        QCOMPARE(reopened.notes().size(), 1);
        QCOMPARE(reopened.notes().at(0).toMap()["text"], "Hello");
        QVERIFY(!reopened.tasks().first().toMap()["done"].toBool());
        QCOMPARE(Json::read(notes).array()[0].toObject()["text"].toString(), "Привет");
    }
    void malformedCurrentFileIsNeverOverwritten()
    {
        QTemporaryDir tmp;
        Paths p{tmp.path(), {}, {}};
        QFile file(tmp.filePath("notes.json"));
        QVERIFY(file.open(QFile::WriteOnly));
        file.write("[{");
        file.close();
        Profile profile(p);
        QVERIFY(profile.problems().contains("notes.json"));
        QCOMPARE(profile.addNote(), -1);
        QVERIFY(file.open(QFile::ReadOnly));
        QCOMPARE(file.readAll(), "[{");
        profile.addTask("Read");
        QCOMPARE(profile.tasks().size(), 1);
    }
};
QTEST_GUILESS_MAIN(ProfileTest)
#include "ProfileTest.moc"
