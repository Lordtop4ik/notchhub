#include "Startup.h"
#include <QCoreApplication>
#include <QDir>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>

#ifdef Q_OS_LINUX
static QString startupDir()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + "/autostart";
}

static bool startupEntry(const QString &name)
{
    const auto path = startupDir() + "/" + name;
    if (!QFileInfo::exists(path)) return false;
    QSettings entry(path,QSettings::IniFormat);
    entry.beginGroup("Desktop Entry");
    return !entry.value("Exec").toString().isEmpty() && !entry.value("Hidden",false).toBool()
           && entry.value("X-GNOME-Autostart-enabled",true).toBool();
}
#endif

bool Platform::startsAtLogin()
{
#ifdef Q_OS_WIN
    QSettings run("HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run",QSettings::NativeFormat);
    return !run.value("NotchHubDesktop").toString().isEmpty();
#elif defined(Q_OS_LINUX)
    return startupEntry("local.notchhub.NotchHub.desktop");
#else
    return false;
#endif
}

bool Platform::legacyStartsAtLogin()
{
#ifdef Q_OS_LINUX
    return startupEntry("notchhub.desktop");
#else
    return false;
#endif
}

bool Platform::setStartup(bool enabled)
{
#ifdef Q_OS_WIN
    QSettings run("HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run",QSettings::NativeFormat);
    if (enabled)
        run.setValue("NotchHubDesktop", "\"" + QDir::toNativeSeparators(QCoreApplication::applicationFilePath()) + "\"");
    else run.remove("NotchHubDesktop");
    run.sync();
    return run.status() == QSettings::NoError;
#elif defined(Q_OS_LINUX)
    const auto dir = startupDir();
    if (!QDir().mkpath(dir)) return false;
    QSaveFile file(dir+"/local.notchhub.NotchHub.desktop");
    if (!file.open(QFile::WriteOnly)) return false;
    // The AppImage mount (or temporary extraction directory) changes at each launch.
    auto exe = qEnvironmentVariable("NOTCHHUB_APPIMAGE");
    if (exe.isEmpty()) exe = QCoreApplication::applicationFilePath();
    if (!QDir::isAbsolutePath(exe)) return false;
    if (exe.contains('\n') || exe.contains('\r')) return false;
    exe.replace("%","%%").replace("\\","\\\\").replace("\"","\\\"").replace("$","\\$").replace("`","\\`");
    const auto body = QString("[Desktop Entry]\nType=Application\nName=NotchHub\nExec=\"%1\"\nHidden=%2\n")
        .arg(exe,enabled ? "false" : "true").toUtf8();
    return file.write(body) == body.size() && file.commit();
#else
    Q_UNUSED(enabled)
    return false;
#endif
}
