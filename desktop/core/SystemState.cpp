#include "SystemState.h"
#include "storage/Profile.h"
#include <cmath>

SystemState::SystemState(Profile *profile) : m_profile(profile)
{
    m_timeout.setSingleShot(true);
    connect(&m_timeout, &QTimer::timeout, this, [this] {
        m_hud.clear();
        emit hudChanged();
    });
}

void SystemState::power(bool battery, int percent)
{
    if (m_powerKnown && battery == m_battery && percent == m_charge)
        return;
    if (m_powerKnown && battery != m_battery && percent >= 0 && m_profile->enabled("show_battery_hud"))
        show("battery", percent);
    m_battery = battery;
    m_charge = percent;
    m_powerKnown = true;
    emit powerChanged();
}

void SystemState::volume(int percent, bool muted)
{
    if (m_volume >= 0 && (percent != m_volume || muted != m_muted) && m_profile->enabled("show_volume_hud"))
        show("volume", percent, muted);
    m_volume = percent;
    m_muted = muted;
}

void SystemState::brightness(int percent)
{
    if (m_light >= 0 && m_light != percent && m_profile->enabled("brightness_hud"))
        show("brightness", percent);
    m_light = percent;
}

void SystemState::show(const QString &kind, int value, bool muted, const QString &text)
{
    m_hud = {{"kind",kind}, {"value",value}, {"muted",muted}, {"text",text}};
    m_timeout.start(text.isEmpty() ? 1500 : 3000);
    emit hudChanged();
}

void SystemState::notify(const QString &text) { show("message", 0, false, text); }

void SystemState::adjust(bool display, double ticks, bool fine)
{
    if (!std::isfinite(ticks) || !ticks) return;
    const auto step = m_profile->values().value(display ? "brightness_step" : "volume_step").toDouble();
    emit adjustRequested(display, qBound(-100., ticks * step * (fine ? 0.25 : 1.), 100.),
                         m_profile->enabled("brightness_all"));
}
