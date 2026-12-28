#pragma once
#include <QObject>
#include <QTimer>
#include <QVariantMap>

class Profile;

class SystemState final : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool onBattery READ onBattery NOTIFY powerChanged)
    Q_PROPERTY(int charge READ charge NOTIFY powerChanged)
    Q_PROPERTY(QVariantMap hud READ hud NOTIFY hudChanged)
public:
    explicit SystemState(Profile *profile);
    bool onBattery() const { return m_battery; }
    int charge() const { return m_charge; }
    const QVariantMap &hud() const { return m_hud; }
    void power(bool battery, int percent);
    void volume(int percent, bool muted);
    void brightness(int percent);
    Q_INVOKABLE void adjust(bool display, double ticks, bool fine);
    Q_INVOKABLE void notify(const QString &text);
signals:
    void resumed();
    void powerChanged();
    void hudChanged();
    void adjustRequested(bool display, double delta, bool allDisplays);
private:
    void show(const QString &kind, int value, bool muted = false, const QString &text = {});
    Profile *m_profile;
    QTimer m_timeout;
    QVariantMap m_hud;
    int m_charge = -1, m_volume = -1, m_light = -1;
    bool m_battery = false, m_muted = false, m_powerKnown = false;
};
