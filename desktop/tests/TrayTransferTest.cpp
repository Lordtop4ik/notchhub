#include "core/Tray.h"
#include <QApplication>
#include <QDragEnterEvent>
#include <QMimeData>
#include <QProcess>
#include <QWidget>
#include <QWindow>
#include <QtTest>
#include <cstdio>

namespace {
// A second application needs the Xdnd selection after the sender's drag
// loop returns. A same-process drop only hands over the QMimeData pointer.
class Receiver final : public QWidget {
    void dragEnterEvent(QDragEnterEvent *event) override
    {
        if (event->mimeData()->hasUrls()) event->acceptProposedAction();
    }

    void dropEvent(QDropEvent *event) override
    {
        QThread::msleep(100); // Make the deferred read deterministic.
        const auto files = event->mimeData()->urls();
        QStringList paths;
        for (const auto &url : files) paths << url.toLocalFile();
        event->acceptProposedAction();
        QCoreApplication::exit(paths == QCoreApplication::arguments().mid(2) ? 0 : 1);
    }
};
}

class TrayTransferTest final : public QObject {
    Q_OBJECT
private slots:
    void dragToAnotherApplication_data()
    {
        QTest::addColumn<bool>("gtk");
        QTest::addColumn<bool>("preload");
        QTest::newRow("Qt") << false << false;
        QTest::newRow("GTK4") << true << false;
        QTest::newRow("GTK4-hover") << true << true;
    }

    void dragToAnotherApplication()
    {
        QTemporaryDir tmp;
        QWindow source;
        source.setGeometry(10,10,180,180);
        source.show();
        QVERIFY(QTest::qWaitForWindowExposed(&source));
        Tray tray({tmp.filePath("data"),{},{}},&source);
        QList<QUrl> urls;
        for (auto name : {"Example #1.txt","Example 2.txt"}) {
            QFile file(tmp.filePath(name));
            QVERIFY(file.open(QFile::WriteOnly));
            file.write(name);
            urls.append(QUrl::fromLocalFile(file.fileName()));
        }
        QMimeData data;
        data.setUrls(urls);
        QVERIFY(tray.drop(&data,false));
        QTRY_COMPARE(tray.items().size(),2);
        tray.selectAll();
        QProcess peer;
        QFETCH(bool, gtk);
        QString program = QCoreApplication::applicationFilePath();
        QStringList args{"--receiver"};
        if (gtk) {
            QFETCH(bool, preload);
            program = "python3";
            if (QProcess::execute(program,{"-c","import gi; gi.require_version('Gtk','4.0')"}) != 0)
                QSKIP("GTK 4 and PyGObject are required for the GTK receiver");
            args = {QFINDTESTDATA("gtk4_receiver.py")};
            auto env = QProcessEnvironment::systemEnvironment();
            if (preload) env.insert("NOTCH_TEST_PRELOAD","1");
            env.insert("GDK_BACKEND","x11");
            env.insert("GSK_RENDERER","cairo");
            peer.setProcessEnvironment(env);
        }
        for (const auto &item : tray.items()) args << item.toMap()["path"].toString();
        peer.start(program,args);
        QVERIFY(peer.waitForReadyRead(4000));
        QCOMPARE(peer.readLine().trimmed(),"ready");
        QCOMPARE(QProcess::execute("xdotool",{"mousemove","70","70","mousedown","1"}),0);
        QProcess pointer;
        pointer.start("xdotool",{"sleep","0.15","mousemove","480","230",
                                  "sleep","0.2","mousemove","510","240","sleep","0.1","mouseup","1"});
        tray.drag(0);
        QTRY_COMPARE_WITH_TIMEOUT(peer.state(),QProcess::NotRunning,4000);
        QCOMPARE(peer.exitStatus(),QProcess::NormalExit);
        QCOMPARE(peer.exitCode(),0);
    }
};

int main(int argc, char **argv)
{
    const QByteArray mode = argc > 1 ? argv[1] : "";
    if (mode != "--isolated" && mode != "--receiver") {
        // All pointer actions belong to a new disposable display.
        QStringList args{"-a",QString::fromLocal8Bit(argv[0]),"--isolated"};
        for (int i = 1; i < argc; ++i) args << QString::fromLocal8Bit(argv[i]);
        return QProcess::execute("xvfb-run",args);
    }
    if (!qgetenv("XAUTHORITY").contains("/xvfb-run.")) return 2;
    qputenv("QT_QPA_PLATFORM","xcb");
    QApplication app(argc,argv);
    if (mode == "--receiver") {
        Receiver target;
        target.setAcceptDrops(true);
        target.setGeometry(350,150,340,280);
        target.show();
        if (!QTest::qWaitForWindowExposed(&target)) return 2;
        std::puts("ready");
        std::fflush(stdout);
        return app.exec();
    }
    TrayTransferTest test;
    auto options = app.arguments();
    options.removeAt(1);
    return QTest::qExec(&test,options);
}

#include "TrayTransferTest.moc"
