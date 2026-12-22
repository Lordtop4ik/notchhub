#pragma once
#include <QObject>
#include <QElapsedTimer>
#include <QTimer>

class PlaybackClock final : public QObject {
    Q_OBJECT
    Q_PROPERTY(double angle READ angle NOTIFY recordFrame)
    Q_PROPERTY(double beat READ beat NOTIFY barsFrame)
public:
    PlaybackClock();
    Q_INVOKABLE void configure(bool record, bool bars);
    double angle() const { return m_angle; }
    double beat() const { return m_beat; }
    bool running() const { return m_timer.isActive(); }
signals:
    void recordFrame();
    void barsFrame();
private:
    void tick();
    void schedule();
    QTimer m_timer;
    QElapsedTimer m_elapsed;
    qint64 m_next = 0, m_last = 0;
    bool m_record = false, m_bars = false;
    double m_angle = 0, m_beat = 0;
};
