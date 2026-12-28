#include "TrayStore.h"
#include <QDir>
#include <QJsonArray>
#include <QJsonObject>
#include <QStorageInfo>
#include <QTemporaryDir>
#include <QUuid>

namespace {
QString uid() { return QUuid::createUuid().toString(QUuid::WithoutBraces); }
QString batches(const Paths &p) { return p.home + "/tray_files"; }
QString indexName(const Paths &p) { return p.home + "/tray.json"; }

bool within(const QString &item, const QString &dir)
{
    if (item.isEmpty() || dir.isEmpty()) return false;
    const auto relative = QDir(dir).relativeFilePath(item);
    return !QDir::isAbsolutePath(relative) && relative != ".." && !relative.startsWith("../");
}

// Refuse links inside copied trees: following a link can escape an imported
// directory, introduce a cycle, or copy unrelated files from another volume.
bool visit(const QFileInfo &info, qint64 &size, const QString &target = {})
{
    if (info.isSymLink() || !info.exists() || !info.isReadable()) return false;
    if (info.isFile()) {
        size += info.size();
        if (target.isEmpty()) return true;
        return QFile::copy(info.filePath(),target) && QFileInfo(target).size() == info.size();
    }
    if (!info.isDir()) return false;
    if (!target.isEmpty() && !QDir().mkpath(target)) return false;
    QDir directory(info.filePath());
    const auto children = directory.entryInfoList(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot);
    for (const auto &child : children) {
        const auto dest = target.isEmpty() ? QString{} : target + "/" + child.fileName();
        if (!visit(child,size,dest)) return false;
    }
    return true;
}

QVariantMap item(const QString &id, const QString &file, bool owned, bool folder)
{
    return {{"id",id}, {"path",file}, {"name",QFileInfo(file).fileName()},
            {"owned",owned}, {"folder",folder}};
}

bool allowedLegacy(const QFileInfo &info, const Paths &p)
{
    const QFileInfo dir(p.legacyData + "/tray_files");
    return !p.legacyData.isEmpty() && !dir.isSymLink() && !info.isSymLink() &&
           within(info.canonicalFilePath(),dir.canonicalFilePath()) &&
           info.canonicalFilePath() != dir.canonicalFilePath();
}
}

TrayStore::Legacy TrayStore::inspect(const Paths &p)
{
    Legacy result;
    const auto source = p.legacyData + "/tray_index.json";
    if (p.legacyData.isEmpty() || !QFileInfo::exists(source)) return result;
    const auto doc = Json::read(source);
    if (!doc.isArray()) { result.error = "index"; return result; }
    for (const auto &v : doc.array()) {
        auto path = v.toObject()["path"].toString();
        if (path.isEmpty() || !QDir::isAbsolutePath(path)) { result.error = "index"; return result; }
        QFileInfo info(path);
        if (!info.exists()) { ++result.missing; continue; }
        if (result.sources.contains(info.canonicalFilePath())) continue;
        if (!allowedLegacy(info,p) || !visit(info,result.bytes)) {
            result.error = "unsafe";
            return result;
        }
        result.sources.append(info.canonicalFilePath());
    }
    return result;
}

TrayStore::Snapshot TrayStore::load(const Paths &p)
{
    Snapshot result;
    QSet<QString> known;
    if (QFileInfo::exists(indexName(p))) {
        const auto index = Json::read(indexName(p)).object();
        if (!index["items"].isArray() || !index["dismissed"].isArray()) {
            result.valid = false;
            return result;
        }
        result.migrated = index["migrated"].toBool();
        result.later = index["later"].toBool();
        for (const auto &id : index["dismissed"].toArray())
            result.dismissed.insert(id.toString());
        for (const auto &v : index["items"].toArray()) {
            const auto entry = v.toObject().toVariantMap();
            const auto id = entry["id"].toString();
            const auto path = entry["path"].toString();
            if (id.isEmpty() || !QDir::isAbsolutePath(path) || known.contains(id)) {
                result.valid = false;
                return result;
            }
            known.insert(id);
            if (!result.dismissed.contains(id))
                result.items.append(entry);
        }
    }

    // Only completed batches carry a manifest. A crash after the directory
    // rename but before the atomic index commit is recoverable on next launch.
    QDir storage(batches(p));
    const auto dirs = storage.entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks,QDir::Time|QDir::Reversed);
    for (const auto &dir : dirs) {
        if (QUuid::fromString(dir.fileName()).isNull()) continue;
        const auto doc = Json::read(dir.filePath()+"/complete.json").object();
        for (const auto &v : doc["items"].toArray()) {
            auto entry = v.toObject().toVariantMap();
            const auto id = entry["id"].toString();
            const QFileInfo file(entry["path"].toString());
            if (id.isEmpty() || known.contains(id) || result.dismissed.contains(id)) continue;
            if (!within(file.canonicalFilePath(),dir.canonicalFilePath())) continue;
            result.items.append(entry);
            known.insert(id);
        }
        if (doc["migration"].toBool()) result.migrated = true;
    }
    return result;
}

bool TrayStore::save(const Paths &p, const Snapshot &s)
{
    if (!s.valid) return false;
    const QJsonObject data{{"items", QJsonArray::fromVariantList(s.items)},
                          {"dismissed", QJsonArray::fromStringList(s.dismissed.values())},
                          {"migrated", s.migrated}, {"later", s.later}};
    return Json::save(indexName(p),QJsonDocument(data));
}

TrayStore::Batch TrayStore::prepare(const Paths &p, const QStringList &sources, const QImage &image,
                                    bool migration, const QString &temporary, qint64 limit)
{
    Batch result;
    result.migration = migration;
    auto fail = [](const QString &reason) { return Batch{{},false,reason}; };
    if (!QDir().mkpath(batches(p))) return fail("write");
    const auto home = QFileInfo(p.home).canonicalFilePath();
    const auto temp = QFileInfo(temporary).canonicalFilePath();
    QStringList copies;
    qint64 bytes = image.sizeInBytes();
    for (const auto &path : sources) {
        const QFileInfo source(path);
        const auto real = source.canonicalFilePath();
        if (real.isEmpty() || (!source.isFile() && !source.isDir())) return fail("missing");
        if (migration && !allowedLegacy(source,p)) return fail("unsafe");
        if (migration || within(real,temp)) {
            if (within(home,real) || within(real,home) || !visit(source,bytes)) return fail("unsafe");
            copies.append(real);
        } else {
            result.items.append(item(uid(), source.absoluteFilePath(), false, source.isDir()));
        }
    }
    if (copies.isEmpty() && image.isNull()) return result;
    QStorageInfo disk(home);
    if ((limit >= 0 && bytes > limit) || (disk.isValid() && disk.bytesAvailable() < bytes))
        return fail("space");

    QTemporaryDir stage(batches(p) + "/.partial-XXXXXX");
    if (!stage.isValid()) return fail("write");
    const auto finalPath = batches(p) + "/" + uid();
    QVariantList owned;
    qint64 written = 0;
    auto destination = [&](const QString &name, bool directory) {
        const auto id = uid();
        const auto relative = "/" + id + "/" + name;
        owned.append(item(id,finalPath+relative,true,directory));
        if (!QDir().mkpath(stage.path()+"/"+id)) return QString{};
        return stage.path()+relative;
    };
    for (const auto &path : copies) {
        const QFileInfo source(path);
        const auto dest = destination(source.fileName(),source.isDir());
        if (dest.isEmpty() || !visit(source,written,dest)) return fail("write");
    }
    if (written != bytes - image.sizeInBytes()) return fail("write");
    if (!image.isNull()) {
        const auto dest = destination("Screenshot.png",false);
        if (dest.isEmpty() || !image.save(dest,"PNG")) return fail("write");
    }
    const QJsonObject manifest{{"migration",migration}, {"items",QJsonArray::fromVariantList(owned)}};
    if (!Json::save(stage.path()+"/complete.json",QJsonDocument(manifest))
        || !QDir().rename(stage.path(),finalPath)) return fail("write");
    stage.setAutoRemove(false);
    result.items.append(owned);
    return result;
}
