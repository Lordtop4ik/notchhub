#include "PlaybackClock.h"
#include <cmath>
#include <numbers>

namespace {
constexpr qint64 second = 1000000000;
constexpr qint64 frameStep = second / 30;
}

PlaybackClock::PlaybackClock()
{
    m_timer.setTimerType(Qt::PreciseTimer);
    m_timer.setSingleShot(true);
    connect(&m_timer, &QTimer::timeout, this, &PlaybackClock::tick);
}

void PlaybackClock::configure(bool record, bool bars)
{
    if (m_record == record && m_bars == bars)
        return;
    if (!m_record && !m_bars) {
        m_elapsed.start();
        m_next = frameStep;
    }
    if (record && !m_record) m_last = m_elapsed.nsecsElapsed();
    m_record = record;
    m_bars = bars;
    if (!record && !bars)
        m_timer.stop();
    else if (!m_timer.isActive())
        schedule();
}

void PlaybackClock::schedule()
{
    m_timer.start(int(qMax<qint64>(1, (m_next - m_elapsed.nsecsElapsed() + 999999) / 1000000)));
}

void PlaybackClock::tick()
{
    const auto now = m_elapsed.nsecsElapsed();
    // Both effects share one 30 Hz deadline. Skip missed frames after suspension.
    if (now >= m_next) {
        m_next = (now / frameStep + 1) * frameStep;
        if (m_record) {
            m_angle = std::fmod(m_angle + (now - m_last) * 2.4 * 180 / (second * std::numbers::pi), 360.);
            m_last = now;
            emit recordFrame();
        }
        if (m_bars) {
            m_beat = double(now) / second;
            emit barsFrame();
        }
    }
    if (m_record || m_bars) schedule();
}
