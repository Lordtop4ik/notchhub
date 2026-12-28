#pragma once
#include <QJsonDocument>
#include <QObject>
#include <QVariantMap>
#include <QSet>

struct Paths {
    QString home;
    QString legacyConfig;
    QString legacyData;
    static Paths system();
};

namespace Json {
bool save(const QString &path, const QJsonDocument &doc);
QJsonDocument read(const QString &path);
}

class Profile final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantMap values READ values NOTIFY changed)
    Q_PROPERTY(QVariantList notes READ notes NOTIFY notesChanged)
    Q_PROPERTY(QVariantList tasks READ tasks NOTIFY tasksChanged)
    Q_PROPERTY(QStringList problems READ problems NOTIFY problemsChanged)
public:
    explicit Profile(const Paths &paths);
    const QVariantMap &values() const { return m_values; }
    const QVariantList &notes() const { return m_notes; }
    const QVariantList &tasks() const { return m_tasks; }
    QStringList problems() const { return m_problems.values(); }
    bool enabled(const QString &name) const { return m_values.value(name).toBool(); }
    Q_INVOKABLE bool setValue(const QString &key, const QVariant &value);
    Q_INVOKABLE int addNote();
    Q_INVOKABLE void editNote(int index, const QString &key, const QVariant &value);
    Q_INVOKABLE void removeNote(int index);
    Q_INVOKABLE void addTask(const QString &title);
    Q_INVOKABLE void toggleTask(int index);
    Q_INVOKABLE void removeTask(int index);
signals:
    void changed();
    void optionChanged(const QString &key);
    void notesChanged();
    void tasksChanged();
    void problemsChanged();
private:
    bool write(const QString &file, const QJsonDocument &doc);
    void saveNotes(const QVariantList &next);
    void saveTasks(const QVariantList &next);
    Paths m_paths;
    QVariantMap m_values;
    QVariantList m_notes, m_tasks;
    QSet<QString> m_problems, m_protected;
};
