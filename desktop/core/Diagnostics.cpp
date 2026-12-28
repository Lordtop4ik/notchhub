#include "Diagnostics.h"
#include "platform/CrashTrace.h"
#include "storage/Profile.h"
#include <QCoreApplication>
#include <QDateTime>
#include <QDesktopServices>
#include <QDir>
#include <QJsonArray>
#include <QNetworkReply>
#include <QRegularExpression>
#include <QSysInfo>
#include <QUuid>

namespace {
const QStringList events = {"", "launch", "updated", "update_check", "settings_opened",
    "crash_detected", "tray_add", "vinyl_enabled", "media", "mirror", "calendar",
    "notes", "timer", "tasks", "clipboard", "shortcuts", "downloads"};
const QStringList modules = {"unknown", "NotchHub", "QtCore", "QtGui", "QtQuick", "QtQml",
                             "runtime", "system"};
const QString platform =
#ifdef Q_OS_WIN
    "Windows";
#else
    "Linux";
#endif

// Only act on our own generated filenames. A user may put other files here.
const QRegularExpression pending(R"(^pending-([0-9]+\.[0-9]+\.[0-9]+(?:-preview[0-9]+)?)-[0-9a-f]{32}\.trace\z)");
const QRegularExpression saved(R"(^crash-[0-9a-f]{32}\.json\z)");

QFileInfoList files(const QString &folder, const QRegularExpression &pattern)
{
    QFileInfoList list;
    if (QFileInfo(folder).isSymLink()) return list;
    for (const auto &f : QDir(folder).entryInfoList(QDir::Files|QDir::NoSymLinks,QDir::Time))
        if (pattern.match(f.fileName()).hasMatch()) list.append(f);
    return list;
}

QJsonObject report(const CrashTrace::Record &data, const QFileInfo &file)
{
    if (data.magic != CrashTrace::Record{}.magic || data.count > 48 || !data.code) return {};
    QJsonArray frames, crumbs;
    for (int i = int(data.count)-1; i >= 0; --i) {
        const auto frame = data.frames[i];
        if (frame.module >= unsigned(modules.size())) return {};
        frames.append(QJsonObject{{"module",modules.at(frame.module)},
                                  {"offset",QString::number(frame.offset,16)}});
    }
    for (const auto id : data.events)
        if (id && id < events.size() && id != Diagnostics::Crash)
            crumbs.append(QJsonObject{{"category","app"},{"message",events[id]}});
    const auto version = pending.match(file.fileName()).captured(1);
    const auto type = platform == "Windows" ? "exception 0x"+QString::number(data.code,16)
                                            : "signal "+QString::number(data.code);
    const QJsonObject exception{{"type",type},{"stacktrace",QJsonObject{{"frames",frames}}}};
    return {{"event_id",QUuid::createUuid().toString(QUuid::Id128)},
            {"timestamp",file.lastModified().toSecsSinceEpoch()},{"release",version},
            {"os",platform},{"os_version",QSysInfo::productVersion()},
            {"arch",QSysInfo::currentCpuArchitecture()},
            {"exception",QJsonObject{{"values",QJsonArray{exception}}}},
            {"breadcrumbs",QJsonObject{{"values",crumbs}}}};
}
}

Diagnostics::Diagnostics(Profile &profile, const QString &home, Transport transport)
    : m_profile(profile), m_transport(std::move(transport)), m_folder(home+"/reports"), m_identity(home+"/analytics.json") {}

Diagnostics::~Diagnostics()
{
    stopRecording();
}

void Diagnostics::stopRecording()
{
    if (!recording()) return;
    CrashTrace::stop();
    QFile::remove(m_session);
    m_session.clear();
}

void Diagnostics::start(const QJsonObject &config)
{
    if (m_started || m_profile.problems().contains("settings.json")) return;
    m_started = true;
    const auto key = config["PostHogKey"].toString();
    if (QRegularExpression(R"(^phc_[a-zA-Z0-9_-]+\z)").match(key).hasMatch()) m_key = key;
    m_region = config["PostHogRegion"] == "us" ? "us" : "eu";
    connect(&m_profile,&Profile::optionChanged,this,&Diagnostics::option);
    configureAnalytics();
    configureReports();
    record(Launch);
    emit changed();
}

void Diagnostics::configureAnalytics()
{
    if (!m_profile.enabled("analytics")) {
        m_network.reset();
        m_id.clear();
        QFile::remove(m_identity);
        return;
    }
    if (!configured()) return;
    const auto old = Json::read(m_identity).object();
    auto id = QUuid(old["id"].toString());
    if (id.isNull()) id = QUuid::createUuid();
    m_id = id.toString(QUuid::WithoutBraces);
    const auto build = QCoreApplication::applicationVersion();
    if (!Json::save(m_identity,QJsonDocument(QJsonObject{{"id",m_id},{"build",build}}))) {
        m_id.clear();
        return;
    }
    m_network = std::make_unique<QNetworkAccessManager>();
    if (!old["build"].toString().isEmpty() && old["build"] != build) record(Updated);
}

void Diagnostics::configureReports()
{
    stopRecording();
    if (QFileInfo(m_folder).isSymLink()) return;
    if (!m_profile.enabled("crashes")) {
        for (const auto &f : files(m_folder,pending) + files(m_folder,saved)) QFile::remove(f.filePath());
        return;
    }
    if (!QDir().mkpath(m_folder)) return;
#ifdef Q_OS_LINUX
    QFile::setPermissions(m_folder,QFile::ReadOwner|QFile::WriteOwner|QFile::ExeOwner);
#endif
    recover();
    const auto path = m_folder+"/pending-"+QCoreApplication::applicationVersion()+"-"+
                      QUuid::createUuid().toString(QUuid::Id128)+".trace";
    if (CrashTrace::start(QFileInfo(path).filesystemFilePath())) m_session = path;
}

void Diagnostics::recover()
{
    for (const auto &file : files(m_folder,pending)) {
        QFile input(file.filePath());
        CrashTrace::Record data;
        QJsonObject object;
        if (file.size() == sizeof(data) && input.open(QFile::ReadOnly)
            && input.read(reinterpret_cast<char*>(&data),sizeof(data)) == sizeof(data))
            object = report(data,file);
        input.close();
        if (!object.isEmpty()) {
            const auto path = m_folder+"/crash-"+object["event_id"].toString()+".json";
            if (!Json::save(path,QJsonDocument(object))) continue;
            if (input.remove()) record(Crash);
        } else input.remove();
    }
    const auto history = files(m_folder,saved);
    for (int i = 10; i < history.size(); ++i) QFile::remove(history.at(i).filePath());
}

int Diagnostics::reports() const { return files(m_folder,saved).size(); }

void Diagnostics::openReports()
{
    if (recording() && !QFileInfo(m_folder).isSymLink())
        QDesktopServices::openUrl(QUrl::fromLocalFile(m_folder));
}

void Diagnostics::option(const QString &key)
{
    if (key == "analytics") configureAnalytics();
    else if (key == "crashes") configureReports();
    else if (key == "player_style" && m_profile.values().value(key) == "vinyl") record(Vinyl);
    else if (m_profile.enabled(key)) {
        static const QHash<QString,Event> features{
            {"widget_music",Music},{"widget_mirror",Mirror},{"widget_calendar",Calendar},
            {"widget_notes",Notes},{"widget_timer",Timer},{"widget_tasks",Tasks},
            {"widget_clipboard",Clipboard},{"widget_actions",Shortcuts},{"show_downloads_banner",Downloads}};
        if (features.contains(key)) record(features.value(key));
    }
    if (key == "analytics" || key == "crashes") emit changed();
}

void Diagnostics::record(Event event)
{
    if (!m_started || !event || event >= events.size()) return;
    if (recording() && event != Crash) CrashTrace::remember(event);
    if (!m_network || (event == Crash && !m_profile.enabled("crashes"))) return;
    const auto build = QCoreApplication::applicationVersion();
    const QJsonObject properties{{"distinct_id",m_id},{"id_scope","installation"},
        {"$process_person_profile",false},{"$geoip_disable",true},{"$ip","0.0.0.0"},
        {"platform",platform},{"version",build.section('-',0,0)},{"build",build}};
    const QJsonObject body{{"api_key",m_key},{"event",events[event]},{"properties",properties}};
    const QUrl endpoint("https://"+m_region+".i.posthog.com/i/v0/e/");
    if (m_transport) return m_transport(endpoint, body);
    QNetworkRequest request(endpoint);
    request.setHeader(QNetworkRequest::ContentTypeHeader,"application/json");
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute,QNetworkRequest::ManualRedirectPolicy);
    request.setTransferTimeout(5000);
    auto *reply = m_network->post(request,QJsonDocument(body).toJson(QJsonDocument::Compact));
    connect(reply,&QNetworkReply::finished,reply,&QObject::deleteLater);
}
