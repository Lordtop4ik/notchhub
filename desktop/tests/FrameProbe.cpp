#include "core/Panel.h"
#include "TrackFixture.h"
#include "platform/Services.h"
#include "platform/Window.h"
#include <QApplication>
#include <QCommandLineParser>
#include <QJsonArray>
#include <QJsonObject>
#include <QMutex>
#include <QQuickItem>
#include <QQuickStyle>
#include <QScreen>
#include <QTemporaryDir>
#include <algorithm>
#include <cstdio>

namespace {
void runFor(int ms)
{
    QEventLoop loop;
    QTimer::singleShot(ms, Qt::PreciseTimer, &loop, &QEventLoop::quit);
    loop.exec();
}

// Collect timestamps at Qt's swap boundary, including the threaded renderer.
// These are submission intervals. Only a compositor trace can show scanout.
struct Sample {
    QElapsedTimer clock;
    QMutex mutex;
    QList<double> stamps;
    int records = 0, bars = 0, geometrySteps = 0;
    QRectF lastRect;

    QJsonObject measure(Panel &panel, const QString &name, int milliseconds,
                         double rate, const std::function<void()> &start)
    {
        QMutexLocker lock(&mutex);
        stamps.clear();
        records = bars = geometrySteps = 0;
        clock.start();
        lock.unlock();
        start();
        runFor(milliseconds);
        lock.relock();
        const double seconds = clock.nsecsElapsed() / 1e9;
        clock.invalidate();
        QJsonObject output{{"scene",name}, {"duration_s",seconds}, {"swaps",int(stamps.size())},
                           {"geometry_steps",geometrySteps},
                           {"vinyl_hz",records/seconds}, {"bars_hz",bars/seconds}, {"target_hz",rate}};
        if (stamps.isEmpty()) return output;
        output["first_ms"] = stamps.first();
        if (stamps.size() < 2) return output;
        const auto span = stamps.last() - stamps.first();
        if (span > 0) output["submission_hz"] = (stamps.size()-1)*1000.0/span;
        QList<double> intervals;
        int missed = 0;
        for (int i=1; i<stamps.size(); ++i) {
            const double delta = stamps[i] - stamps[i-1];
            intervals.append(delta);
            missed += qMax(0, qRound(delta * rate / 1000.) - 1);
        }
        std::sort(intervals.begin(), intervals.end());
        output["p50_ms"] = intervals.at((intervals.size()-1)/2);
        output["p95_ms"] = intervals.at(qCeil(intervals.size() * .95)-1);
        output["max_ms"] = intervals.last();
        if (rate > 0) output["estimated_missed_fraction"] = double(missed)/(missed + intervals.size());
        return output;
    }
};
}

int main(int argc, char **argv)
{
    Platform::selectBackend(argc, argv);
    QApplication app(argc, argv);
    app.setApplicationName("notchhub-frame-probe");
    app.setDesktopFileName("local.notchhub.NotchHub");
    QQuickStyle::setStyle("Basic");
    QTemporaryDir tmp;
    if (!tmp.isValid()) return 2;
    QCommandLineParser options;
    options.addHelpOption();
    options.addOption({"services","Connect system media, display and power services."});
    options.addOption({"hold","Keep the island in a fixed scene for external measurements.","idle|playing|battery"});
    options.addOption({"seconds","How long to hold the scene (1–86400 seconds).","duration","1900"});
    options.process(app);
    const bool live = options.isSet("services");
    const auto scene = options.value("hold");
    const int duration = options.value("seconds").toInt();
    if (duration < 1 || duration > 86400 ||
        (!scene.isEmpty() && scene != "idle" && scene != "playing" && scene != "battery"))
        options.showHelp(2);
    Sample sample;
    Panel panel({tmp.path(),{},{}});
    panel.profile.setValue("hover_to_open",false);
    panel.profile.setValue("show_battery_hud",false);
    panel.profile.setValue("song_preview",false);
    panel.profile.setValue("player_style","vinyl");
    panel.load();
    auto *root = panel.rootObject();
    if (!root) return 2;
    root->setProperty("pinned",true);
    QObject services;
    if (live) Platform::start(panel,&services);
    Track track{"probe","1","Golden Hour","North Shore"};
    track.image = illustration(true);
    track.durationMs = 10800000;
    track.playing = true;
    if (!scene.isEmpty()) {
        panel.show();
        runFor(1200);
        if (!panel.isExposed() || panel.media.live()) return 3;
        if (scene != "idle") {
            panel.media.update(track);
            panel.systemState.power(scene == "battery",70);
        }
        qInfo("Ready: %s, PID %lld",qPrintable(scene),static_cast<long long>(app.applicationPid()));
        QTimer::singleShot(duration*1000,Qt::PreciseTimer,&app,&QCoreApplication::quit);
        return app.exec();
    }
    QObject::connect(&panel,&QQuickWindow::frameSwapped,&panel,[&] {
        QMutexLocker lock(&sample.mutex);
        if (sample.clock.isValid()) sample.stamps.append(sample.clock.nsecsElapsed()/1e6);
    }, Qt::DirectConnection);
    QObject::connect(&panel.clock,&PlaybackClock::recordFrame,&panel,[&] { ++sample.records; });
    QObject::connect(&panel.clock,&PlaybackClock::barsFrame,&panel,[&] { ++sample.bars; });
    QObject::connect(&panel,&QQuickWindow::afterAnimating,&panel,[&] {
        const auto rect = root->property("islandRect").toRectF();
        if (sample.lastRect != rect) ++sample.geometrySteps;
        sample.lastRect = rect;
    });
    panel.show();
    runFor(1200);
    if (!panel.isExposed() || panel.media.live()) {
        qWarning("Expose the panel and pause external players before starting the probe.");
        return 3;
    }
    const double display = panel.screen()->refreshRate();
    const double rate = qBound(60., display, 240.);
    QJsonArray rows;
    auto collect = [&](const QString &name, int ms, double hz, const std::function<void()> &start) {
        rows.append(sample.measure(panel,name,ms,hz,start));
    };
    collect("idle",2000,0,[] {});
    collect("first_open",750,rate,[&] { root->setProperty("expanded",true); });
    root->setProperty("expanded",false);
    runFor(700);
    collect("open",750,rate,[&] { root->setProperty("expanded",true); });
    collect("tray",700,rate,[&] { root->setProperty("tray",true); });
    root->setProperty("expanded",false);
    root->setProperty("tray",false);
    panel.media.update(track);
    panel.systemState.power(false,70);
    runFor(900);
    collect("vinyl_ac",3000,30,[] {});
    collect("vinyl_battery",3000,30,[&] { panel.systemState.power(true,70); });
    collect("vinyl_ac_again",3000,30,[&] { panel.systemState.power(false,70); });
    collect("open_playing",750,rate,[&] { root->setProperty("expanded",true); });
    runFor(150);
    const auto nextCover = illustration(false);
    collect("track",1680,rate,[&] {
        track.id = "2";
        track.title = "After Midnight";
        track.image = nextCover;
        panel.media.update(track);
    });
    root->setProperty("tray",true);
    runFor(900);
    collect("hidden_player",2000,0,[] {});
    const auto api = panel.rendererInterface()->graphicsApi();
    const QString renderer = api == QSGRendererInterface::Software ? "software"
                           : api == QSGRendererInterface::OpenGL ? "opengl"
                           : api == QSGRendererInterface::Direct3D11 ? "d3d11"
                           : api == QSGRendererInterface::Vulkan ? "vulkan" : "other";
    const QJsonObject report{{"os",QSysInfo::prettyProductName()}, {"qt",qVersion()},
        {"backend",QGuiApplication::platformName()}, {"services",live}, {"display_hz",display},
        {"scale",panel.devicePixelRatio()}, {"renderer",renderer}, {"simulated_power",true}, {"samples",rows}};
    const auto json = QJsonDocument(report).toJson();
    std::fwrite(json.constData(),1,json.size(),stdout);
    return 0;
}
