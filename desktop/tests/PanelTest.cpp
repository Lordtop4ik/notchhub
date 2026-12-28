#include "core/Geometry.h"
#include "core/Panel.h"
#include <QClipboard>
#include <QMimeData>
#include <QQuickItem>
#include <QQuickStyle>
#include <QSignalSpy>
#include <QtTest>

class PanelTest : public QObject {
    Q_OBJECT
private slots:
    void initTestCase() { QQuickStyle::setStyle("Basic"); }
    void screenBounds()
    {
        QCOMPARE(Geometry::window({-1920, 30, 1920, 1050}, 0), QRect(-1450,30,980,254));
        QCOMPARE(Geometry::window({20, 45, 600, 500}, 10), QRect(20,55,600,254));
        QCOMPARE(Geometry::window({0,0,500,200}, 42), QRect(0,0,500,200));
    }
    void springAtHighRefreshAndReversal()
    {
        IslandMotion motion;
        const QVector4D closed(200,32,6,10), open(580,186,18,28);
        motion.moveTo(closed,false,false,false);
        motion.moveTo(open,true,false,true);
        for (int tick=4; tick<=100; tick+=4) {
            const auto prior = motion.frame();
            motion.setCurrentTime(tick);
            QVERIFY(motion.frame().x() > prior.x());
            QVERIFY(motion.frame().y() > prior.y());
        }
        const auto interrupted = motion.frame();
        motion.moveTo(closed,false,true,true);
        QVERIFY((motion.frame()-interrupted).length() < 0.001f);
        motion.setCurrentTime(motion.duration());
        QCOMPARE(motion.frame(),closed);
        QCOMPARE(motion.state(),QAbstractAnimation::Stopped);
    }
    void sharedPlaybackClock()
    {
        PlaybackClock clock;
        QSignalSpy records(&clock,&PlaybackClock::recordFrame);
        QSignalSpy bars(&clock,&PlaybackClock::barsFrame);
        clock.configure(true,true);
        QTRY_VERIFY(clock.beat() >= 0.3);
        QCOMPARE(records.count(),bars.count());
        QVERIFY(records.count() <= clock.beat() * 30 + 1);
        const auto angle = clock.angle();
        const auto prior = clock.beat();
        clock.configure(false,true);
        QVERIFY(bars.wait(1000));
        QVERIFY(clock.beat() > prior);
        QCOMPARE(clock.angle(),angle);
        clock.configure(true,false);
        const auto pausedBeat = clock.beat();
        QVERIFY(records.wait(1000));
        QVERIFY(clock.angle() != angle);
        QCOMPARE(clock.beat(),pausedBeat);
        clock.configure(false,false);
        QVERIFY(!clock.running());
    }

    void shareFallbackRequiresConfirmation()
    {
        // The offscreen QPA has its own clipboard. Never change a desktop's
        // real clipboard or open a native share sheet in the test suite.
        if (QGuiApplication::platformName() != "offscreen") QSKIP("Requires the offscreen test clipboard");
        QTemporaryDir tmp;
        const auto file = tmp.filePath("Shared #1.txt");
        QFile source(file);
        QVERIFY(source.open(QFile::WriteOnly));
        source.write("original");
        source.close();
        const QList<QUrl> urls{QUrl::fromLocalFile(file)};
        QMimeData data;
        data.setUrls(urls);
        auto *clipboard = QGuiApplication::clipboard();
        clipboard->setText("untouched");
        bool available = true;
        int requests = 0;
        Tray tray({tmp.filePath("app"),{},{}},nullptr,
                  [&](QWindow *,const QList<QUrl> &paths,std::function<void()> fallback) {
            ++requests;
            QCOMPARE(paths,urls);
            if (!available) fallback();
        });
        QVERIFY(tray.drop(&data,true));
        QVERIFY(!tray.sharing());
        QCOMPARE(requests,1);
        QCOMPARE(clipboard->text(),"untouched");
        available = false;
        QVERIFY(tray.drop(&data,true));
        QVERIFY(tray.sharing());
        tray.confirmCopy(false);
        QCOMPARE(clipboard->text(),"untouched");
        QVERIFY(!tray.sharing());
        QVERIFY(tray.drop(&data,true));
        QSignalSpy copied(&tray,&Tray::copied);
        QCOMPARE(copied.count(),0);
        tray.confirmCopy(true);
        QCOMPARE(copied.count(),1);
        QCOMPARE(clipboard->mimeData()->urls(),urls);
        QVERIFY(tray.items().isEmpty());
        QVERIFY(QFileInfo::exists(file));
        data.setUrls({QUrl("https://example.com/a")});
        QVERIFY(!tray.drop(&data,true));
        QCOMPARE(requests,3);
    }
    void inputAndIdle()
    {
        QTemporaryDir tmp;
        Panel view({tmp.path(), {}, {}});
        view.load();
        QVERIFY(view.rootObject());
        view.show();
        QVERIFY(QTest::qWaitForWindowExposed(&view));
        auto *root = view.rootObject();
        auto center = view.width()/2;
        QVERIFY(view.mask().contains({center,10}));
        QVERIFY(!view.mask().contains({center-98,26}));
        QVERIFY(!view.mask().contains({center,50}));
        root->setProperty("pinned", true);
        root->setProperty("expanded", true);
        QTRY_VERIFY(view.mask().contains({center-235,120}));
        root->setProperty("expanded", false);
        QTRY_VERIFY(!view.mask().contains({center,60}));
        root->setProperty("expanded", true);
        root->setProperty("tray", true);
        QTRY_COMPARE(root->property("islandRect").toRectF().height(), 156.0);
        QVERIFY(!view.mask().contains({center-300,145}));
        QTest::qWait(300);
        QSignalSpy frames(&view, &QQuickWindow::frameSwapped);
        QTest::qWait(350);
        QCOMPARE(frames.count(), 0);
    }
};
QTEST_MAIN(PanelTest)
#include "PanelTest.moc"
