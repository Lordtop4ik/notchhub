#pragma once
#include <QNetworkAccessManager>
#include <QUrl>
#include <QVersionNumber>
#include <QTimer>
#include <QPointer>

class Profile;

struct Release {
    QString version;
    QString name;
    QUrl url;
    qint64 size = 0;
    QByteArray sha256;
    enum class Package { Windows, AppImage, Deb };
    static Package package();
    static QString asset(const QString &version, Package package);
    static Release find(const QJsonArray &releases, const QString &installed, Package package);
#ifdef Q_OS_LINUX
    bool replaceAppImage(const QString &cached, const QString &running) const;
#endif
    bool verify(const QString &path) const;
};

class Updater final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString state READ state NOTIFY changed)
    Q_PROPERTY(QString version READ version NOTIFY changed)
    Q_PROPERTY(QString installed READ installed CONSTANT)
public:
    explicit Updater(Profile &profile);
    QString state() const { return m_state; }
    QString version() const { return m_release.version; }
    QString installed() const;
    void enableAutomaticChecks();
    Q_INVOKABLE void check();
    Q_INVOKABLE void download();
    Q_INVOKABLE void install();
signals:
    void changed();
private:
    void status(const QString &state);
    void checkNow(bool automatic);
    QString target() const;
    Profile &m_profile;
    QNetworkAccessManager m_network;
    QPointer<QNetworkReply> m_pending;
    Release m_release;
    QString m_state = "idle";
    QTimer m_timer;
};
