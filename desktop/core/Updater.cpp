#include "Updater.h"
#include "storage/Profile.h"
#include <QCoreApplication>
#include <climits>
#include <QCryptographicHash>
#include <QDir>
#include <QFutureWatcher>
#include <QJsonArray>
#include <QJsonObject>
#include <QNetworkReply>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QSysInfo>
#include <QtConcurrent/QtConcurrentRun>

namespace {
constexpr qint64 maxPackage = 200 * 1024 * 1024;
const QString repository = "Lordtop4ik/notchhub";
}

Release::Package Release::package()
{
#ifdef Q_OS_WIN
    return Package::Windows;
#else
    return qEnvironmentVariableIsEmpty("NOTCHHUB_APPIMAGE") ? Package::Deb : Package::AppImage;
#endif
}

QString Release::asset(const QString &version, Package package)
{
    if (package == Package::Windows) return "NotchHub-Desktop-" + version + "-x64.exe";
    if (package == Package::AppImage) return "NotchHub-Desktop-" + version + "-x86_64.AppImage";
    QString arch = QSysInfo::currentCpuArchitecture();
    if (arch == "x86_64") arch = "amd64";
    return "notchhub-desktop_" + version + "_" + QSysInfo::productType() + QSysInfo::productVersion() +
            "_" + arch + ".deb";
}

Release Release::find(const QJsonArray &releases, const QString &installed, Package package)
{
    static const QRegularExpression format(
        R"(^([0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5})(?:-preview([1-9][0-9]{0,8}))?\z)");
    static const QRegularExpression hashPattern(R"(^sha256:([a-f0-9]{64})\z)");
    const auto current = format.match(installed);
    if (!current.hasMatch()) return {};
    const bool previews = !current.captured(2).isEmpty();
    // A final release sorts after every preview of the same version.
    const auto rank = [](const QRegularExpressionMatch &match) {
        const auto preview = match.captured(2);
        return std::pair{QVersionNumber::fromString(match.captured(1)),
                         preview.isEmpty() ? INT_MAX : preview.toInt()};
    };
    Release result;
    auto newest = rank(current);
    for (const auto &value : releases) {
        const auto release = value.toObject();
        const QString tag = release["tag_name"].toString();
        if (release["draft"].toBool() || !tag.startsWith("desktop-v")) continue;
        const QString version = tag.mid(9);
        const auto match = format.match(version);
        if (!match.hasMatch()) continue;
        const bool preview = !match.captured(2).isEmpty();
        if (preview != release["prerelease"].toBool() || (preview && !previews)) continue;
        const auto number = rank(match);
        if (number <= newest) continue;
        const QString name = asset(version, package);
        const QUrl expected("https://github.com/" + repository + "/releases/download/" + tag + "/" + name);
        for (const auto &entry : release["assets"].toArray()) {
            const auto candidate = entry.toObject();
            const auto hash = hashPattern.match(candidate["digest"].toString());
            const auto size = candidate["size"].toInteger();
            if (candidate["name"] != name || QUrl(candidate["browser_download_url"].toString()) != expected ||
                size <= 0 || size > maxPackage || !hash.hasMatch()) continue;
            newest = number;
            result = {version,name,expected,size,QByteArray::fromHex(hash.captured(1).toLatin1())};
        }
    }
    return result;
}

bool Release::verify(const QString &path) const
{
    QFile file(path);
    if (size <= 0 || sha256.size() != 32 || QFileInfo(path).isSymLink() ||
        !file.open(QFile::ReadOnly) || file.size() != size) return false;
    QCryptographicHash hash(QCryptographicHash::Sha256);
    return hash.addData(&file) && hash.result() == sha256;
}

#ifdef Q_OS_LINUX
bool Release::replaceAppImage(const QString &cached, const QString &running) const
{
    // Never truncate the mounted image. Commit an independently verified
    // sibling file by rename, keeping the launch path and autostart intact.
    const QFileInfo original(running);
    if (!original.isAbsolute() || original.isSymLink() || !original.isFile()
        || !original.isExecutable() || !original.isWritable() || QFileInfo(cached).isSymLink()
        || original == QFileInfo(cached) || size <= 0 || size > maxPackage) return false;
    QFile old(running), source(cached);
    const auto image = [](QFile &file) {
        if (!file.open(QFile::ReadOnly)) return false;
        const auto header = file.peek(12);
        return header.startsWith("\x7f" "ELF") && header.mid(8,3) == "AI\x02";
    };
    if (!image(old) || !image(source) || source.size() != size) return false;
    QSaveFile next(running);
    if (!next.open(QFile::WriteOnly)) return false;
    QCryptographicHash hash(QCryptographicHash::Sha256);
    while (next.pos() < size) {
        const auto bytes = source.read(qMin<qint64>(1024*1024, size - next.pos()));
        if (bytes.isEmpty() || next.write(bytes) != bytes.size()) return false;
        hash.addData(bytes);
    }
    return source.atEnd() && hash.result() == sha256 &&
           next.setPermissions(original.permissions()) && next.commit();
}
#endif

Updater::Updater(Profile &profile) : m_profile(profile) {}

QString Updater::installed() const { return QStringLiteral(NOTCH_VERSION); }

void Updater::enableAutomaticChecks()
{
    m_timer.setInterval(12*3600*1000);
    connect(&m_timer,&QTimer::timeout,this,[this] { checkNow(true); });
    connect(&m_profile,&Profile::optionChanged,this,[this](const QString &key) {
        if (key == "updates") {
            if (m_profile.enabled("updates")) m_timer.start();
            else m_timer.stop();
        }
    });
    if (m_profile.enabled("updates")) {
        m_timer.start();
        QTimer::singleShot(15000,this,[this] { if (m_state == "idle") checkNow(true); });
    }
}

void Updater::status(const QString &state)
{
    m_state = state;
    emit changed();
}

QString Updater::target() const
{
    return QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + "/updates/" + m_release.name;
}

void Updater::check() { checkNow(false); }

void Updater::checkNow(bool automatic)
{
    if (m_pending || m_state == "installed" || m_state == "installing" || m_state == "verifying" ||
        (automatic && (!m_profile.enabled("updates") || m_state == "ready"))) return;
    status("checking");
    QNetworkRequest request(QUrl("https://api.github.com/repos/"+repository+"/releases?per_page=50"));
    request.setRawHeader("User-Agent","NotchHub-Desktop");
    request.setTransferTimeout(15000);
    auto *reply = m_network.get(request);
    m_pending = reply;
    connect(reply,&QNetworkReply::readyRead,reply,[reply] {
        if (reply->bytesAvailable() > 5*1024*1024) reply->abort();
    });
    connect(reply,&QNetworkReply::finished,this,[this,reply,automatic] {
        reply->deleteLater();
        m_pending = nullptr;
        const auto list = QJsonDocument::fromJson(reply->readAll());
        if (reply->error() || !list.isArray()) { status("error"); return; }
        m_release = Release::find(list.array(), installed(), Release::package());
        status(m_release.name.isEmpty() ? "current" : "available");
        if (automatic && m_profile.enabled("updates") && m_profile.enabled("auto_download")) download();
    });
}

void Updater::download()
{
    if (m_pending || m_state != "available" || m_release.name.isEmpty()) return;
    if (!QDir().mkpath(QFileInfo(target()).absolutePath())) { status("error"); return; }
    auto output = std::make_shared<QSaveFile>(target());
    if (!output->open(QFile::WriteOnly)) { status("error"); return; }
    status("downloading");
    QNetworkRequest request(m_release.url);
    request.setTransferTimeout(30000);
    auto *reply = m_network.get(request);
    m_pending = reply;
    reply->setReadBufferSize(1024*1024);
    auto hash = std::make_shared<QCryptographicHash>(QCryptographicHash::Sha256);
    connect(reply,&QNetworkReply::readyRead,this,[this,reply,output,hash] {
        auto bytes = reply->readAll();
        if (output->pos()+bytes.size() > m_release.size || output->write(bytes) != bytes.size()) {
            reply->abort();
            return;
        }
        hash->addData(bytes);
    });
    connect(reply,&QNetworkReply::finished,this,[this,reply,output,hash] {
        reply->deleteLater();
        m_pending = nullptr;
        const bool ok = !reply->error() && m_release.size == output->pos()
                        && hash->result() == m_release.sha256 && output->commit();
        status(ok ? "ready" : "error");
    });
}

void Updater::install()
{
    // Called only by the explicit confirmation in Preferences.
    if (m_state != "ready" || m_pending) return;
#ifdef Q_OS_LINUX
    if (Release::package() == Release::Package::AppImage) {
        status("installing");
        auto *job = new QFutureWatcher<bool>(this);
        connect(job,&QFutureWatcherBase::finished,this,[this,job] {
            status(job->result() ? "installed" : "imageError");
            job->deleteLater();
        });
        job->setFuture(QtConcurrent::run([asset=m_release, file=target(),
                                          running=qEnvironmentVariable("NOTCHHUB_APPIMAGE")] {
            return asset.replaceAppImage(file, running);
        }));
        return;
    }
#endif
    status("verifying");
    auto *watcher = new QFutureWatcher<bool>(this);
    connect(watcher,&QFutureWatcherBase::finished,this,[this,watcher] {
        watcher->deleteLater();
        if (!watcher->result()) { status("error"); return; }
#ifdef Q_OS_WIN
        if (QProcess::startDetached(target(),QStringList{})) QCoreApplication::quit();
        else status("error");
#elif defined(Q_OS_LINUX)
        auto *installer = new QProcess(this);
        connect(installer,&QProcess::errorOccurred,this,[this,installer] {
            status("error");
            installer->deleteLater();
        });
        connect(installer,&QProcess::finished,this,[this,installer](int code,QProcess::ExitStatus exit) {
            status(!code && exit == QProcess::NormalExit ? "installed" : "error");
            installer->deleteLater();
        });
        status("installing");
        installer->start("/usr/bin/pkexec",{"/usr/bin/apt-get","--no-remove","--yes","install",target()});
#else
        status("error");
#endif
    });
    watcher->setFuture(QtConcurrent::run([asset=m_release,file=target()] { return asset.verify(file); }));
}
