#pragma once
#include <QObject>
#include <QFileSystemWatcher>
#include <QElapsedTimer>
#include <QTimer>
#include <QVariantMap>

class Downloads final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantMap status READ status NOTIFY changed)
public:
    explicit Downloads();
    void watch(const QString &folder);
    const QVariantMap &status() const { return m_status; }
    Q_INVOKABLE void reveal();
signals:
    void changed();
    void completed();
private:
    struct Partial {
        qint64 size = 0, modified = 0;
        bool existing = false;
        QString finalPath;
    };
    void scan();
    QFileSystemWatcher m_files;
    QTimer m_rescan, m_clear;
    QElapsedTimer m_sample;
    QString m_folder;
    QMap<QString,Partial> m_prior;
    QVariantMap m_status;
    quint64 m_serial = 0;
};
