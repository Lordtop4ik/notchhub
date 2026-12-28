#include "IslandMotion.h"
#include <cmath>
#include <numbers>

void IslandMotion::moveTo(QVector4D target, bool open, bool snappy, bool animated)
{
    if (m_target == target && animated) return;
    stop();
    m_target = target;
    if (!animated || m_frame.isNull()) {
        m_velocity = {};
        m_frame = target;
        emit frameChanged();
        return;
    }

    // Match NotchContainerView.notchSpring. A change of direction carries the
    // current velocity into the new spring instead of jumping to either endpoint.
    const double response = open ? (snappy ? 0.28 : 0.42) : (snappy ? 0.22 : 0.34);
    const double damping = open ? (snappy ? 0.84 : 0.78) : (snappy ? 0.90 : 0.86);
    m_omega = 2 * std::numbers::pi / response;
    m_decay = damping * m_omega;
    m_frequency = m_omega * std::sqrt(1 - damping*damping);
    m_duration = qCeil(8000 / m_decay);
    m_displacement = m_frame - target;
    m_initialVelocity = m_velocity;
    start();
}

void IslandMotion::updateCurrentTime(int milliseconds)
{
    // Evaluate the analytic damped oscillator at Qt's animation time. A fixed
    // 16 ms integrator would repeat poses on 120, 144 and 240 Hz displays.
    if (milliseconds >= m_duration) {
        m_frame = m_target;
        m_velocity = {};
    } else {
        const double t = milliseconds / 1000.;
        const double envelope = std::exp(-m_decay*t);
        const double c = std::cos(m_frequency*t) * envelope;
        const double s = std::sin(m_frequency*t) * envelope / m_frequency;
        m_frame = m_target + m_displacement * float(c + m_decay*s) + m_initialVelocity * float(s);
        m_velocity = m_initialVelocity * float(c - m_decay*s) - m_displacement * float(m_omega*m_omega*s);
    }
    emit frameChanged();
}
