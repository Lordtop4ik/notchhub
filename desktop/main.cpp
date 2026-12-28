#include "core/Panel.h"
#include "platform/Window.h"
#include "platform/Services.h"
#include <QApplication>
#include <QCommandLineParser>
#include <QDir>
#include <QFileInfo>
#include <QLocalServer>
#include <QLocalSocket>
#include <QLockFile>
#include <QMenu>
#include <QQuickStyle>
#include <QStandardPaths>
#include <QSystemTrayIcon>
#include <QTemporaryDir>

int main(int argc, char **argv)
{
    Platform::selectBackend(argc, argv);
    QApplication app(argc, argv);
    app.setQuitOnLastWindowClosed(false);
    app.setApplicationName("notchhub-desktop");
    app.setApplicationVersion(NOTCH_VERSION);
    app.setApplicationDisplayName("NotchHub");
    app.setDesktopFileName("local.notchhub.NotchHub");
    app.setWindowIcon(QIcon(":/AppIcon.png"));
    QQuickStyle::setStyle("Basic");

    QCommandLineParser parser;
    parser.addHelpOption();
    parser.addVersionOption();
    parser.addOption({"settings","Open settings."});
    parser.addOption({"smoke-test","Load the packaged panel in a temporary profile, then exit."});
    parser.process(app);
    const bool smoke = parser.isSet("smoke-test");
    std::unique_ptr<QTemporaryDir> temp;
    Paths paths;
    if (smoke) {
        temp = std::make_unique<QTemporaryDir>();
        if (!temp->isValid()) return 2;
        paths.home = temp->path();
    } else paths = Paths::system();
    if (paths.home.isEmpty() || !QDir().mkpath(paths.home)) return 2;
    QLockFile lock(paths.home+"/instance.lock");
    lock.setStaleLockTime(0);
    const auto address = "notchhub-desktop-" + QString::number(qHash(paths.home,0),16);
    if (!lock.tryLock()) {
        QLocalSocket peer;
        peer.connectToServer(address);
        return peer.waitForConnected(700) ? 0 : 2;
    }
    QLocalServer server;
    server.setSocketOptions(QLocalServer::UserAccessOption);
    QLocalServer::removeServer(address);
    server.listen(address);
    Panel panel(paths);
    if (!smoke) panel.diagnostics.start(Json::read(":/desktop-telemetry.json").object());
    panel.load();
    if (!panel.rootObject()) return 1;
    QObject services;
    if (!smoke) {
        panel.widgets.enableClipboard();
        panel.updater.enableAutomaticChecks();
        auto updateDownloads = [&panel] {
            panel.downloads.watch(panel.profile.enabled("show_downloads_banner")
                ? QStandardPaths::writableLocation(QStandardPaths::DownloadLocation) : QString{});
        };
        QObject::connect(&panel.profile,&Profile::changed,&panel,updateDownloads);
        updateDownloads();
        QObject::connect(&panel.widgets,&Widgets::finished,&app,[] { QApplication::beep(); });
    }
    QObject::connect(&server,&QLocalServer::newConnection,&panel,[&] {
        while (auto *peer = server.nextPendingConnection()) peer->deleteLater();
        panel.showSettings();
    });
    Platform::start(panel,&services);
    QMenu menu;
    auto *settings = menu.addAction("",&panel,&Panel::showSettings);
    auto *quit = menu.addAction("",&panel,&Panel::quit);
    auto labelMenu = [&] {
        const bool ru = panel.profile.values()["language"] == "ru";
        settings->setText(ru ? "Настройки" : "Settings");
        quit->setText(ru ? "Выйти из NotchHub" : "Quit NotchHub");
    };
    QObject::connect(&panel.profile,&Profile::changed,&menu,labelMenu);
    labelMenu();
    QSystemTrayIcon tray(app.windowIcon());
    tray.setContextMenu(&menu);
    tray.setToolTip("NotchHub");
    QObject::connect(&tray,&QSystemTrayIcon::activated,&panel,[&](auto reason) {
        if (reason == QSystemTrayIcon::Trigger) panel.showSettings();
    });
    if (!smoke && QSystemTrayIcon::isSystemTrayAvailable()) tray.show();
    panel.show();
    if (parser.isSet("settings")) panel.showSettings();
    if (smoke) QTimer::singleShot(1200,&app,[&] { app.exit(panel.isExposed() ? 0 : 3); });
    return app.exec();
}
