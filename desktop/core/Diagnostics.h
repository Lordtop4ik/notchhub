#pragma once
#include <QObject>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <memory>
#include <functional>

class Profile;

class Diagnostics final : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool configured READ configured NOTIFY changed)
    Q_PROPERTY(bool recording READ recording NOTIFY changed)
    Q_PROPERTY(int reports READ reports NOTIFY changed)
public:
    enum Event : quint8 {
        Launch = 1, Updated, Check, Settings, Crash, TrayAdd, Vinyl, Music, Mirror,
        Calendar, Notes, Timer, Tasks, Clipboard, Shortcuts, Downloads
    };
    using Transport = std::function<void(const QUrl &, const QJsonObject &)>;
    Diagnostics(Profile &profile, const QString &home, Transport transport = {});
    ~Diagnostics() override;
    void start(const QJsonObject &config);
    void record(Event event);
    bool configured() const { return !m_key.isEmpty(); }
    bool recording() const { return !m_session.isEmpty(); }
    int reports() const;
    Q_INVOKABLE void openReports();
    Q_INVOKABLE void settingsOpened() { record(Settings); }
signals:
    void changed();
private:
    void configureReports();
    void configureAnalytics();
    void recover();
    void option(const QString &key);
    Profile &m_profile;
    Transport m_transport;
    QString m_folder, m_identity, m_key, m_region, m_id;
    QString m_session;
    void stopRecording();
    std::unique_ptr<QNetworkAccessManager> m_network;
    bool m_started = false;
};
