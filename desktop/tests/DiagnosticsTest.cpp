#include "core/Diagnostics.h"
#include "storage/Profile.h"
#include <QtTest>
#include <csignal>
#ifdef Q_OS_LINUX
#include <sys/resource.h>
#elif defined(Q_OS_WIN)
#include <windows.h>
#endif

namespace {
const QJsonObject config{{"PostHogKey","phc_test"},{"PostHogRegion","eu"}};
}

class DiagnosticsTest : public QObject {
    Q_OBJECT
private slots:
    void privacy()
    {
        QTemporaryDir tmp;
        QVERIFY(tmp.isValid());
        Profile profile({tmp.path(),{},{}});
        QList<QJsonObject> sent;
        Diagnostics d(profile,tmp.path(),[&](const QUrl &url,const QJsonObject &body) {
            QCOMPARE(url.host(),"eu.i.posthog.com");
            sent.append(body);
        });
        d.start(config);
        QVERIFY(d.recording());
        QVERIFY(profile.setValue("crashes",false));
        QCOMPARE(sent.size(),1);
        const auto first = sent.first()["properties"].toObject()["distinct_id"].toString();
        QVERIFY(!QUuid(first).isNull());
        d.record(Diagnostics::Crash);
        d.record(static_cast<Diagnostics::Event>(250));
        QCOMPARE(sent.size(),1);
        QVERIFY(profile.setValue("widget_notes",true));
        QCOMPARE(sent.last()["event"],"notes");
        QVERIFY(profile.setValue("analytics",false));
        QVERIFY(!QFileInfo::exists(tmp.filePath("analytics.json")));
        d.record(Diagnostics::Settings);
        QCOMPARE(sent.size(),2);
        QVERIFY(profile.setValue("analytics",true));
        d.record(Diagnostics::Check);
        const auto properties = sent.last()["properties"].toObject();
        QVERIFY(properties["distinct_id"].toString() != first);
        QVERIFY(!properties["$process_person_profile"].toBool(true));
        QVERIFY(properties["$geoip_disable"].toBool());
    }

    void recoveryGuards()
    {
        QTemporaryDir tmp;
        QVERIFY(tmp.isValid());
        QDir reports(tmp.filePath("reports"));
        QVERIFY(reports.mkpath("."));
        auto file = [&](const QString &prefix, const QString &suffix) {
            return reports.filePath(prefix+QUuid::createUuid().toString(QUuid::Id128)+suffix);
        };
        for (int i=0; i<12; ++i)
            QVERIFY(Json::save(file("crash-", ".json"),QJsonDocument(QJsonObject{})));
        const auto truncated = file("pending-2.0.0-", ".trace");
        QVERIFY(Json::save(truncated,QJsonDocument(QJsonObject{})));
        int sends = 0;
        auto send = [&](const QUrl &,const QJsonObject &) { ++sends; };
        {
            Profile profile({tmp.path(),{},{}});
            Diagnostics d(profile,tmp.path(),send);
            d.start(config);
            QCOMPARE(d.reports(),10);
            QCOMPARE(sends,1);
            QVERIFY(!QFileInfo::exists(truncated));
        }
        QVERIFY(reports.entryList({"*.trace"},QDir::Files).isEmpty());
        QVERIFY(Json::save(tmp.filePath("settings.json"),QJsonDocument(QJsonArray{})));
        Profile broken({tmp.path(),{},{}});
        Diagnostics d(broken,tmp.path(),send);
        d.start(config);
        QCOMPARE(sends,1);
        QVERIFY(!d.recording());
        QCOMPARE(d.reports(),10);
    }

    void nativeCrash_data()
    {
        QTest::addColumn<QString>("mode");
        QTest::newRow("abort") << QStringLiteral("abort");
        QTest::newRow("fault") << QStringLiteral("fault");
    }

    void nativeCrash()
    {
        QTemporaryDir tmp;
        QVERIFY(tmp.isValid());
        QFETCH(QString,mode);
        QProcess child;
        child.start(QCoreApplication::applicationFilePath(),{"--child",tmp.path(),mode});
        QVERIFY(child.waitForFinished(10000));
        QVERIFY(child.exitCode()!=0 && child.exitCode()!=42);
        Profile profile({tmp.path(),{},{}});
        QList<QJsonObject> sent;
        auto send = [&](const QUrl &,const QJsonObject &body) { sent.append(body); };
        QVERIFY(profile.enabled("analytics"));
        {
            Diagnostics d(profile,tmp.path(),send);
            d.start(config);
            QCOMPARE(d.reports(),1);
            QCOMPARE(sent.size(),2);
            QCOMPARE(sent.first()["event"],"crash_detected");
            const auto payload = QJsonDocument(sent.first()).toJson();
            QVERIFY(!payload.contains("frames") && !payload.contains("tray_add"));
            QDir reports(tmp.filePath("reports"));
            const auto path = reports.filePath(reports.entryList({"crash-*.json"},QDir::Files).first());
            auto report = Json::read(path);
            QVERIFY(!report.toJson().contains(tmp.path().toUtf8()));
            QCOMPARE(report["release"],"2.0.0-preview3");
            auto crumbs = report["breadcrumbs"]["values"].toArray();
            QCOMPARE(crumbs.size(),16);
            QCOMPARE(crumbs.last().toObject()["message"],"tray_add");
            const auto frames = report["exception"]["values"][0]["stacktrace"]["frames"].toArray();
            QVERIFY(!frames.isEmpty());
            QVERIFY(frames.size() <= 48);
            QVERIFY(profile.setValue("analytics",false));
        }
        Diagnostics again(profile,tmp.path(),send);
        again.start(config);
        QCOMPARE(again.reports(),1);
        QCOMPARE(sent.size(),2);
        QFile unrelated(tmp.filePath("reports/keep.json"));
        QVERIFY(unrelated.open(QFile::WriteOnly));
        unrelated.close();
        QVERIFY(profile.setValue("crashes",false));
        QVERIFY(!again.recording());
        QCOMPARE(again.reports(),0);
        QVERIFY(unrelated.exists());
    }
};

int main(int argc, char **argv)
{
    QCoreApplication app(argc,argv);
    app.setApplicationVersion("2.0.0-preview4");
    if (app.arguments().value(1) == "--child") {
#ifdef Q_OS_LINUX
        const rlimit limit{0,0};
        setrlimit(RLIMIT_CORE,&limit);
#elif defined(Q_OS_WIN)
        SetErrorMode(SEM_NOGPFAULTERRORBOX);
#endif
        app.setApplicationVersion("2.0.0-preview3");
        const auto home = app.arguments().at(2);
        Profile profile({home,{},{}});
        Diagnostics d(profile,home);
        d.start({});
        if (!d.recording()) return 42;
        for (int i=0; i<20; ++i) d.record(Diagnostics::Settings);
        d.record(Diagnostics::TrayAdd);
        if (app.arguments().value(3) == "fault") {
#ifdef Q_OS_WIN
            RaiseException(0xe0001234,EXCEPTION_NONCONTINUABLE,0,nullptr);
#else
            std::raise(SIGSEGV);
#endif
            return 42;
        }
        std::abort();
    }
    DiagnosticsTest test;
    return QTest::qExec(&test,argc,argv);
}

#include "DiagnosticsTest.moc"
