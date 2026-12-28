#include "core/Panel.h"
#include "TrackFixture.h"
#include <QMimeData>
#include <QDropEvent>
#include <QQuickItem>
#include <QQuickStyle>
#include <QtTest>

namespace {
// Repeater delegates belong to the visual tree, not the QObject parent tree.
QQuickItem *visualChild(QQuickItem *parent, const QString &name)
{
    for (auto *item : parent->childItems()) {
        if (item->objectName() == name) return item;
        if (auto *match = visualChild(item,name)) return match;
    }
    return nullptr;
}

void capture(Panel &panel, const QString &name)
{
    const auto dir = qEnvironmentVariable("NOTCH_CAPTURE_DIR");
    if (dir.isEmpty()) return;
    auto image = panel.grabWindow();
    QVERIFY(!image.isNull());
    QVERIFY(image.save(dir + "/" + name + ".png"));
}

// Optional filmstrip for visual review. Save after the scene has finished so
// that PNG compression does not stall the animation. Performance measurements
// are separate (notch-frame-probe), without synchronous window grabs.
class Recording {
public:
    explicit Recording(Panel &panel)
    {
        if (dir.isEmpty()) return;
        timer.setTimerType(Qt::PreciseTimer);
        QObject::connect(&timer,&QTimer::timeout,&panel,[this,&panel] {
            if (frames.size() >= 360) { timer.stop(); return; }
            auto image = panel.grabWindow();
            if (image.isNull()) return;
            if (image.width() > 980) image = image.scaledToWidth(980,Qt::SmoothTransformation);
            const auto width = qMin(680,image.width());
            frames.append({clock.elapsed(),image.copy((image.width()-width)/2,0,width,qMin(218,image.height()))});
        });
        clock.start();
        timer.start(16);
    }
    void finish(const QString &name)
    {
        if (dir.isEmpty()) return;
        timer.stop();
        QVERIFY(frames.size() > 10);
        for (const auto &[ms,frame] : std::as_const(frames))
            QVERIFY(frame.save(dir+"/"+name+"-"+QString::number(ms).rightJustified(6,'0')+".png"));
    }
private:
    const QString dir = qEnvironmentVariable("NOTCH_RECORD_DIR");
    QTimer timer;
    QElapsedTimer clock;
    QList<QPair<qint64,QImage>> frames;
};
}

class RenderTest : public QObject {
    Q_OBJECT
private slots:
    void initTestCase()
    {
        QQuickStyle::setStyle("Basic");
    }

    void preferences()
    {
        QTemporaryDir tmp;
        Panel panel({tmp.path(),{},{}});
        panel.profile.setValue("language","ru");
        panel.diagnostics.start({});
        panel.load();
        QVERIFY(panel.rootObject());
        panel.show();
        panel.showSettings();
        auto *window = panel.rootObject()->findChild<QQuickWindow*>("preferences");
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        for (int i=0; i<5; ++i) {
            window->setProperty("page",i);
            QTest::qWait(70);
            const auto dir = qEnvironmentVariable("NOTCH_CAPTURE_DIR");
            if (!dir.isEmpty()) QVERIFY(window->grabWindow().save(dir+"/settings-"+QString::number(i)+".png"));
        }
        window->hide();
    }

    void quitWhileEditing()
    {
        QTemporaryDir tmp;
        const Paths paths{tmp.path(),{},{}};
        {
            Panel panel(paths);
            panel.profile.setValue("widget_notes",true);
            panel.load();
            QVERIFY(panel.rootObject());
            panel.rootObject()->setProperty("expanded",true);
            panel.show();
            QVERIFY(QTest::qWaitForWindowExposed(&panel));
            QTRY_VERIFY(visualChild(panel.rootObject(),"noteEditor"));
            auto *editor = visualChild(panel.rootObject(),"noteEditor");
            editor->forceActiveFocus();
            editor->setProperty("text","Last keystroke");
            // Destroy the scene before the debounce timer fires.
        }
        Profile restored(paths);
        QCOMPARE(restored.notes().size(),1);
        QCOMPARE(restored.notes().first().toMap()["text"],"Last keystroke");
    }

    void tools()
    {
        QTemporaryDir tmp;
        Panel panel({tmp.path(),{},{}});
        panel.profile.setValue("language","ru");
        panel.profile.setValue("widget_music",false);
        for (auto key : {"notes","timer","tasks","mirror","clipboard","actions","calendar"})
            panel.profile.setValue(QString("widget_")+key,true);
        panel.profile.addNote();
        panel.profile.editNote(0,"text","Разобрать фото и выбрать треки для поездки.");
        panel.profile.addTask("Зарядить ноутбук");
        panel.profile.addTask("Забрать билеты");
        panel.profile.toggleTask(0);
        panel.load();
        auto *root = panel.rootObject();
        QVERIFY(root);
        root->setProperty("pinned",true);
        root->setProperty("expanded",true);
        panel.show();
        QVERIFY(QTest::qWaitForWindowExposed(&panel));
        auto *minutes = visualChild(root,"minutesDial");
        QVERIFY(minutes);
        QTRY_COMPARE(minutes->property("currentIndex").toInt(), 5);
        QTest::qWait(700);
        auto *viewport = root->findChild<QQuickItem*>("widgetScroll");
        QVERIFY(viewport);
        QVERIFY(viewport->property("contentWidth").toInt() > 1250);
        capture(panel,"widgets1");
        viewport->setProperty("contentX",viewport->property("contentWidth").toReal()-viewport->width());
        QTest::qWait(200);
        capture(panel,"widgets2");
        QVERIFY(!panel.clock.running());
        panel.widgets.startTimer(65);
        QCOMPARE(panel.widgets.timers().first().toMap()["time"],"01:05");
        panel.widgets.toggle(0);
        panel.widgets.update(QDateTime::currentMSecsSinceEpoch()+70000);
        QCOMPARE(panel.widgets.timers().size(),1);
        panel.widgets.toggle(0);
        QSignalSpy expired(&panel.widgets,&Widgets::finished);
        panel.widgets.update(QDateTime::currentMSecsSinceEpoch()+70000);
        QCOMPARE(expired.count(),1);
        QVERIFY(panel.widgets.timers().isEmpty());
    }

    void importFromSettings()
    {
        QTemporaryDir tmp;
        const Paths paths{tmp.filePath("current"),{},tmp.filePath("legacy")};
        const auto source = paths.legacyData + "/tray_files/batch/Sample.txt";
        const auto index = paths.legacyData + "/tray_index.json";
        QVERIFY(QDir().mkpath(QFileInfo(source).absolutePath()));
        QFile old(source);
        QVERIFY(old.open(QFile::WriteOnly));
        QCOMPARE(old.write(QByteArray(32768,'a')),32768);
        old.close();
        QVERIFY(Json::save(index,QJsonDocument(QJsonArray{QJsonObject{{"path",source}}})));
        auto click = [](QQuickWindow *window, QQuickItem *button) {
            const auto center = button->mapToScene(button->boundingRect().center()).toPoint();
            QVERIFY(QRect(QPoint{},window->size()).contains(center));
            QTest::mouseClick(window,Qt::LeftButton,{},center);
        };
        {
            Panel panel(paths);
            panel.profile.setValue("language","ru");
            panel.load();
            panel.show();
            QVERIFY(QTest::qWaitForWindowExposed(&panel));
            auto *root = panel.rootObject();
            QVERIFY(root);
            QTRY_VERIFY(panel.files.offer() && root->property("open").toBool());
            QVERIFY(root->property("shelf").toBool());
            QTRY_COMPARE(panel.motion.state(),QAbstractAnimation::Stopped);
            auto *later = visualChild(root,"trayDialogCancel");
            QVERIFY(later && later->isVisible());
            capture(panel,"import");
            click(&panel,later);
            QTRY_VERIFY(!panel.files.offer());
            QVERIFY(panel.files.items().isEmpty());
            QVERIFY(!QFileInfo::exists(paths.home + "/tray_files"));
        }
        {
            Panel panel(paths);
            panel.load();
            panel.show();
            panel.showSettings();
            auto *root = panel.rootObject();
            QVERIFY(root);
            auto *window = root->findChild<QQuickWindow*>("preferences");
            QVERIFY(window && QTest::qWaitForWindowExposed(window));
            window->setProperty("page",4);
            QTRY_VERIFY(panel.files.legacyAvailable());
            QVERIFY(!panel.files.offer());
            auto *retry = visualChild(window->contentItem(),"importTray");
            QTRY_VERIFY(retry && retry->isVisible());
            // A visible Column can still be waiting for its layout pass.
            QSignalSpy rendered(window,&QQuickWindow::frameSwapped);
            window->update();
            QTRY_VERIFY(!rendered.isEmpty());
            click(window,retry);
            QTRY_VERIFY(panel.files.offer() && !window->isVisible());
            QTRY_COMPARE(panel.motion.state(),QAbstractAnimation::Stopped);
            auto *accept = visualChild(root,"trayDialogAccept");
            QVERIFY(accept && accept->isVisible());
            click(&panel,accept);
            QTRY_COMPARE(panel.files.items().size(),1);
            QVERIFY(!panel.files.legacyAvailable());
            const auto item = panel.files.items().first().toMap();
            QVERIFY(item["owned"].toBool());
            QFile copy(item["path"].toString());
            QVERIFY(copy.fileName() != source && copy.open(QFile::ReadOnly));
            QVERIFY(old.open(QFile::ReadOnly));
            QCOMPARE(copy.readAll(),old.readAll());
        }
        const auto reloaded = TrayStore::load(paths);
        QVERIFY(reloaded.migrated);
        QCOMPARE(reloaded.items.size(),1);
        QCOMPARE(Json::read(index).array().first().toObject()["path"].toString(),source);
    }

    void toolbarIcons()
    {
        QTemporaryDir tmp;
        Panel panel({tmp.path(),{},{}});
        panel.load();
        auto *root = panel.rootObject();
        QVERIFY(root);
        root->setProperty("pinned",true);
        root->setProperty("expanded",true);
        panel.show();
        QVERIFY(QTest::qWaitForWindowExposed(&panel));
        QTRY_COMPARE(panel.motion.state(),QAbstractAnimation::Stopped);
        const auto *button = visualChild(root,"settingsButton");
        QVERIFY(button && button->isVisible());
        capture(panel,"toolbar");
        const auto image = panel.grabWindow();
        QVERIFY(!image.isNull());
        const double scale = image.width()/double(panel.width());
        const auto rect = button->mapRectToScene(button->boundingRect());
        const auto area = QTransform::fromScale(scale,scale).mapRect(rect).toAlignedRect();
        QVERIFY(image.rect().contains(area));
        int upper = 0, lower = 0;
        for (int y=area.top(); y<=area.bottom(); ++y)
            for (int x=area.left(); x<=area.right(); ++x)
                if (qGray(image.pixel(x,y)) > 96)
                    ++(y < area.center().y() ? upper : lower);
        QVERIFY(upper > 6 && lower > 6);
    }

    void transitionBounds()
    {
        QTemporaryDir tmp;
        Panel panel({tmp.path(),{},{}});
        panel.load();
        auto *root = panel.rootObject();
        QVERIFY(root);
        root->setProperty("pinned",true);
        root->setProperty("tray",true);
        root->setProperty("expanded",true);
        panel.show();
        QVERIFY(QTest::qWaitForWindowExposed(&panel));
        QTRY_COMPARE(panel.motion.state(),QAbstractAnimation::Stopped);
        // Freeze an intermediate pose. A rectangular clip on the outer item
        // alone lets the tab titles and the dashed outline escape the curves.
        panel.motion.moveTo({522,112,21,34},true,false,false);
        QTRY_COMPARE(panel.mask().boundingRect().height(),112);
        capture(panel,"intermediate");
        const auto image = panel.grabWindow();
        QVERIFY(!image.isNull());
        const auto scale = image.width()/double(panel.width());
        const QRegion mask = panel.mask();
        int leaks = 0;
        for (int y=0; y<image.height(); ++y) {
            for (int x=0; x<image.width(); ++x) {
                const auto pixel = image.pixel(x,y);
                if (qAlpha(pixel) > 8 && qGray(pixel) > 8 &&
                    !mask.intersects(QRect(int(x/scale)-2,int(y/scale)-2,5,5))) ++leaks;
            }
        }
        QCOMPARE(leaks,0);
    }

    void shelf()
    {
        QVERIFY2(!QImage(":/ui/folder.svg").isNull(),"The Qt SVG image plugin is required by Tray");
        QTemporaryDir tmp;
        Panel panel({tmp.filePath("profile"),{},{}});
        panel.profile.setValue("language","ru");
        panel.profile.setValue("accent_theme","Mint");
        panel.load();
        auto *root = panel.rootObject();
        QVERIFY(root);
        panel.show();
        QVERIFY(QTest::qWaitForWindowExposed(&panel));
        root->setProperty("pinned",true);
        QList<QUrl> urls;
        for (auto name : {"Music","Covers","Studio","Notes.txt","Mix.zip","Dawn #2.png","Track.mp3"}) {
            auto path = tmp.filePath(name);
            if (!QFileInfo(path).suffix().isEmpty()) {
                QFile f(path);
                QVERIFY(f.open(QFile::WriteOnly));
                f.write(QString(name).endsWith(".png") ? illustration(true) : QByteArray("Example"));
            } else {
                QVERIFY(QDir().mkpath(path));
            }
            urls.append(QUrl::fromLocalFile(path));
        }
        QMimeData data;
        data.setUrls(urls);
        Recording film(panel);
        const QPoint point(panel.width()/2+30,15);
        QDragEnterEvent enter(point,Qt::CopyAction,&data,Qt::LeftButton,{});
        QCoreApplication::sendEvent(&panel,&enter);
        QVERIFY(enter.isAccepted());
        QTest::qWait(600);
        capture(panel,"drop");
        QDropEvent drop(point,Qt::CopyAction,&data,Qt::LeftButton,{});
        QCoreApplication::sendEvent(&panel,&drop);
        QVERIFY(drop.isAccepted());
        // Keep the drop target in place while the worker commits the files.
        // A close/open cycle here causes a flash even for a very small file.
        QVERIFY(root->property("open").toBool());
        QVERIFY(root->property("shelf").toBool());
        QTRY_COMPARE(panel.files.items().size(),7);
        QCOMPARE(panel.files.thumbnail(5).fileName(),"Dawn #2.png");
        QVERIFY(panel.files.thumbnail(2).isEmpty());
        QTest::qWait(450);
        auto *list = root->findChild<QQuickItem*>("trayFiles");
        QVERIFY(list);
        QTRY_VERIFY(list->property("contentX").toReal() > 0);
        QTest::mouseClick(&panel,Qt::LeftButton,{},QPoint(panel.width()/2,16));
        panel.requestActivate();
        QTRY_VERIFY(panel.isActive());
        QTest::keyClick(&panel,Qt::Key_Right);
        QTRY_COMPARE(panel.files.focusIndex(),0);
        QTRY_VERIFY(list->property("contentX").toReal() < 1);
        QTest::keyClick(&panel,Qt::Key_Right);
        QTest::keyClick(&panel,Qt::Key_Right,Qt::ShiftModifier);
        QCOMPARE(panel.files.selected(),QVariantList({1,2}));
        QTest::qWait(200);
        capture(panel,"selection");
        // Verify the visible feedback without writing to the desktop clipboard.
        panel.files.copied();
        QCOMPARE(panel.systemState.hud()["text"],"Скопировано");
        film.finish("tray");
        auto *preview = root->findChild<QQuickWindow*>("filePreview");
        QVERIFY(preview);
        QTest::keyClick(&panel,Qt::Key_Space);
        QTRY_VERIFY(preview->isVisible());
        QTRY_COMPARE(panel.files.previewInfo()["name"],"Studio");
        QTest::keyClick(preview,Qt::Key_Left);
        QTRY_COMPARE(panel.files.previewInfo()["name"],"Covers");
        QTest::keyClick(preview,Qt::Key_Space);
        QTRY_VERIFY(!preview->isVisible());
        panel.files.select(3,0);
        panel.files.requestPreview(1);
        panel.files.requestPreview(3);
        QTRY_COMPARE(panel.files.previewInfo()["content"], "Example");
        QCOMPARE(panel.files.previewInfo()["name"],"Notes.txt");
        panel.files.closePreview();
        QVERIFY(panel.files.previewInfo().isEmpty());
        panel.files.removeSelected();
        QCOMPARE(panel.files.items().size(),6);
        QVERIFY(QFileInfo::exists(tmp.filePath("Notes.txt")));
        panel.files.selectAll();
        panel.files.removeSelected();
        QVERIFY(panel.files.items().isEmpty());
    }

    void player()
    {
        QTemporaryDir tmp;
        Panel panel({tmp.path(),{},{}});
        QVERIFY(panel.profile.setValue("player_style","vinyl"));
        QVERIFY(panel.profile.setValue("hover_to_open",false));
        panel.load();
        auto *root = panel.rootObject();
        QVERIFY(root);
        panel.show();
        QVERIFY(QTest::qWaitForWindowExposed(&panel));
        capture(panel, "idle");
        Recording film(panel);
        Track t{"session","1","After Midnight","North Shore"};
        t.playing = t.canSeek = true;
        t.positionMs = 72000;
        t.durationMs = 192000;
        t.image = illustration(false);
        panel.media.update(t);
        QTRY_VERIFY(!panel.media.cover().isEmpty());
        QVERIFY(panel.clock.running());
        panel.hide();
        QTRY_VERIFY(!panel.clock.running());
        panel.show();
        QTRY_VERIFY(panel.clock.running());
        QTest::qWait(550);
        capture(panel,"compact");
        auto *compact = root->findChild<QQuickItem*>("compactArtwork");
        QVERIFY(compact && compact->isVisible());
        const auto center = compact->mapToScene({10,12}).toPoint();
        QSignalSpy compactCommands(&panel.media,&Media::command);
        panel.profile.setValue("hover_to_open",true);
        QTest::mouseMove(&panel,center);
        QTest::qWait(210);
        QTest::mouseClick(&panel,Qt::LeftButton,{},center);
        QCOMPARE(compactCommands.count(),1);
        QCOMPARE(compactCommands.first().at(2).toString(),"toggle");
        QVERIFY(!root->property("expanded").toBool());
        panel.profile.setValue("hover_to_open",false);
        QTest::mouseMove(&panel,{panel.width()/2,15});
        root->setProperty("pinned",true);
        root->setProperty("expanded",true);
        QTest::qWait(110);
        capture(panel,"open-1");
        QTest::qWait(440);
        capture(panel,"nook");
        panel.profile.setValue("ambient_glow",true);
        QTest::qWait(220);
        capture(panel,"glow");
        QSignalSpy frame(&panel.clock,&PlaybackClock::recordFrame);
        for (bool battery : {false,true,false}) {
            const auto angle = panel.clock.angle();
            panel.systemState.power(battery,60);
            QCOMPARE(panel.clock.angle(),angle);
            frame.clear();
            QElapsedTimer elapsed;
            elapsed.start();
            QTest::qWait(450);
            QVERIFY(frame.count() > 5);
            QVERIFY(frame.count() <= elapsed.elapsed() * 30 / 1000 + 1);
        }
        t.id = "2";
        t.title = "Golden Hour";
        t.artist = "Solstice";
        t.positionMs = 9000;
        t.image = illustration(true);
        panel.media.update(t);
        QTest::qWait(350);
        capture(panel,"lift");
        QTest::qWait(310);
        capture(panel,"leaving");
        QTest::qWait(300);
        capture(panel,"arriving");
        QTest::qWait(800);
        capture(panel,"changed");
        auto *button = root->findChild<QQuickItem*>("playPause");
        QVERIFY(button && button->isVisible());
        QSignalSpy commands(&panel.media,&Media::command);
        QTest::mouseClick(&panel,Qt::LeftButton,{},button->mapToScene({10,10}).toPoint());
        QCOMPARE(commands.count(), 1);
        QCOMPARE(commands.first().at(2).toString(),"toggle");
        auto *slider = root->findChild<QQuickItem*>("trackSlider");
        QVERIFY(slider && slider->isEnabled());
        QTest::mouseClick(&panel,Qt::LeftButton,{},slider->mapToScene({slider->width()/2,9}).toPoint());
        QCOMPARE(commands.count(),2);
        QCOMPARE(commands.last().at(0).toString(),"session");
        QCOMPARE(commands.last().at(1).toString(),"2");
        QCOMPARE(commands.last().at(2).toString(),"seek");
        QVERIFY(qAbs(commands.last().at(3).toLongLong()-t.durationMs/2)<1100);
        root->setProperty("tray",true);
        QTRY_VERIFY(!panel.clock.running());
        QTest::qWait(600);
        capture(panel, "tray");
        panel.systemState.volume(26,false);
        panel.systemState.volume(64,false);
        root->setProperty("expanded",false);
        QTest::qWait(600);
        capture(panel, "volume");
        film.finish("player");
        QCOMPARE(panel.systemState.hud()["value"],64);
        t.playing = false;
        panel.media.update(t);
        QVERIFY(!panel.clock.running());
    }
};
QTEST_MAIN(RenderTest)
#include "RenderTest.moc"
