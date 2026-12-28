#include "Profile.h"
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QJsonArray>
#include <QJsonObject>
#include <QLocale>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUuid>

Paths Paths::system()
{
    using S = QStandardPaths;
    Paths paths{S::writableLocation(S::AppLocalDataLocation), {}, {}};
#ifdef Q_OS_LINUX
    paths.legacyConfig = S::writableLocation(S::GenericConfigLocation) + "/notchhub";
    paths.legacyData = S::writableLocation(S::GenericDataLocation) + "/notchhub";
#endif
    return paths;
}

bool Json::save(const QString &path, const QJsonDocument &doc)
{
    if (!QDir().mkpath(QFileInfo(path).absolutePath()))
        return false;
    QSaveFile file(path);
    if (!file.open(QFile::WriteOnly))
        return false;
    file.setPermissions(QFile::ReadOwner | QFile::WriteOwner);
    const auto bytes = doc.toJson(QJsonDocument::Compact);
    return file.write(bytes) == bytes.size() && file.commit();
}

QJsonDocument Json::read(const QString &path)
{
    QFile file(path);
    if (!file.open(QFile::ReadOnly))
        return {};
    return QJsonDocument::fromJson(file.readAll());
}

namespace {
const QVariantMap defaults {
    {"language", QLocale::system().language() == QLocale::Russian ? "ru" : "en"},
    {"updates", true}, {"auto_download", false}, {"dual_drop", true},
    {"enable_nook", true}, {"snappy", false}, {"width_offset", 0}, {"content_padding", 16},
    {"song_preview", true}, {"volume_step", 6.25}, {"brightness_step", 6.25},
    {"brightness_hud", true}, {"brightness_all", false}, {"crashes", true},
    {"analytics", true}, {"hover_to_open", true}, {"hide_in_fullscreen", false}, {"hover_open_delay_ms", 160},
    {"auto_open_tray_on_files", true}, {"top_offset_px", 0}, {"player_style", "classic"},
    {"artwork_corner_radius", 5}, {"accent_theme", "Blue"}, {"live_music", true},
    {"live_timer", true}, {"live_tray_badge", true}, {"show_volume_hud", true},
    {"visualizer_style", "spectrograph"}, {"colored_visualizer", true},
    {"glass_opacity", 1.0}, {"ambient_glow", false}, {"show_battery_hud", true},
    {"show_idle_clock", false}, {"show_track_progress", true}, {"show_downloads_banner", false},
    {"launch_at_login", false}, {"widget_music", true}, {"widget_mirror", false},
    {"widget_calendar", false}, {"widget_notes", false}, {"widget_timer", false},
    {"widget_tasks", false}, {"widget_clipboard", false}, {"widget_actions", false}
};
QVariant normalize(const QString &key, QVariant value)
{
    const auto ref = defaults.value(key);
    if (!ref.isValid() || QJsonValue::fromVariant(value).type() != QJsonValue::fromVariant(ref).type())
        return {};
    if (key == "language" && value != "ru" && value != "en")
        return {};
    if (key == "player_style" && value != "classic" && value != "vinyl")
        return {};
    static const QMap<QString, QPair<double, double>> ranges{
        {"width_offset", {-60, 120}}, {"top_offset_px", {0, 100}},
        {"content_padding", {8, 24}}, {"hover_open_delay_ms", {0, 3000}},
        {"volume_step", {1, 100}}, {"brightness_step", {1, 100}},
        {"glass_opacity", {0.7, 1}}, {"artwork_corner_radius", {0, 10}}
    };
    if (ranges.contains(key)) {
        const auto [low, high] = ranges.value(key);
        value = qBound(low, value.toDouble(), high);
    }
    value.convert(ref.metaType());
    return value;
}

QString newId() { return QUuid::createUuid().toString(QUuid::WithoutBraces); }
}

Profile::Profile(const Paths &paths) : m_paths(paths), m_values(defaults)
{
    // Each destination is its own atomic migration marker. Failed imports can
    // be retried without reverting edits already made in other categories.
    for (QString file : {"settings.json", "notes.json", "tasks.json"}) {
        const QString target = paths.home + "/" + file;
        const bool current = QFileInfo::exists(target);
        if (!current && paths.legacyConfig.isEmpty())
            continue;
        const auto source = current ? target : paths.legacyConfig + "/" + file;
        if (!QFileInfo::exists(source))
            continue;
        const auto doc = Json::read(source);
        const bool settings = file == "settings.json";
        if ((settings && !doc.isObject()) || (!settings && !doc.isArray())) {
            m_problems.insert(file);
            if (current)
                m_protected.insert(file);
            continue;
        }
        if (settings) {
            const auto imported = doc.object().toVariantMap();
            for (auto i = imported.begin(); i != imported.end(); ++i) {
                auto value = normalize(i.key(), i.value());
                if (value.isValid())
                    m_values[i.key()] = value;
            }
            if (!current)
                write(file, QJsonDocument::fromVariant(m_values));
        } else {
            auto &items = file == "notes.json" ? m_notes : m_tasks;
            const QString field = file == "notes.json" ? "text" : "title";
            for (const auto &entry : doc.array()) {
                auto item = entry.toObject();
                if (!item.value(field).isString()) {
                    m_problems.insert(file);
                    continue;
                }
                if (item.value("id").toString().isEmpty())
                    item["id"] = newId();
                items.append(item.toVariantMap());
            }
            if (m_problems.contains(file))
                m_protected.insert(file);
            else if (!current)
                write(file, QJsonDocument::fromVariant(items));
        }
    }
}

bool Profile::write(const QString &file, const QJsonDocument &doc)
{
    if (m_protected.contains(file))
        return false;
    bool ok = Json::save(m_paths.home + "/" + file, doc);
    if (ok) m_problems.remove(file);
    else m_problems.insert(file);
    emit problemsChanged();
    return ok;
}

bool Profile::setValue(const QString &key, const QVariant &value)
{
    const auto normalized = normalize(key, value);
    if (!normalized.isValid())
        return false;
    if (m_values.value(key) == normalized)
        return true;
    auto next = m_values;
    next[key] = normalized;
    if (!write("settings.json", QJsonDocument::fromVariant(next)))
        return false;
    m_values = next;
    emit changed();
    emit optionChanged(key);
    return true;
}

void Profile::saveNotes(const QVariantList &next)
{
    if (write("notes.json", QJsonDocument::fromVariant(next))) {
        m_notes = next;
        emit notesChanged();
    }
}

int Profile::addNote()
{
    auto next = m_notes;
    next.append(QVariantMap{{"id", newId()}, {"text", ""}, {"color", "#f5c542"}});
    saveNotes(next);
    return int(m_notes.size()) - 1;
}

void Profile::editNote(int index, const QString &key, const QVariant &value)
{
    if (index < 0 || index >= m_notes.size()
        || !QStringList{"text","color","bold","italic","underline"}.contains(key))
        return;
    auto next = m_notes;
    auto item = next.at(index).toMap();
    if (item.value(key) == value)
        return;
    item[key] = value;
    item["updated_at"] = QDateTime::currentMSecsSinceEpoch() / 1000.0;
    next[index] = item;
    saveNotes(next);
}

void Profile::removeNote(int index)
{
    if (index < 0 || index >= m_notes.size()) return;
    auto next = m_notes;
    next.removeAt(index);
    saveNotes(next);
}

void Profile::saveTasks(const QVariantList &next)
{
    if (write("tasks.json", QJsonDocument::fromVariant(next))) {
        m_tasks = next;
        emit tasksChanged();
    }
}

void Profile::addTask(const QString &title)
{
    if (title.trimmed().isEmpty()) return;
    auto next = m_tasks;
    next.append(QVariantMap{{"id", newId()}, {"title", title.trimmed()}, {"done", false}});
    saveTasks(next);
}

void Profile::toggleTask(int index)
{
    if (index < 0 || index >= m_tasks.size()) return;
    auto next = m_tasks;
    auto item = next.at(index).toMap();
    item["done"] = !item.value("done").toBool();
    next[index] = item;
    saveTasks(next);
}

void Profile::removeTask(int index)
{
    if (index < 0 || index >= m_tasks.size()) return;
    auto next = m_tasks;
    next.removeAt(index);
    saveTasks(next);
}
