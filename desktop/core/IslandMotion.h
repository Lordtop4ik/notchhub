#pragma once
#include <QAbstractAnimation>
#include <QVector4D>

// One spring drives width, height and both corner radii on the same display tick.
class IslandMotion final : public QAbstractAnimation {
    Q_OBJECT
    Q_PROPERTY(QVector4D frame READ frame NOTIFY frameChanged)
public:
    QVector4D frame() const { return m_frame; }
    int duration() const override { return m_duration; }
    Q_INVOKABLE void moveTo(QVector4D target, bool open, bool snappy, bool animated);
signals:
    void frameChanged();
private:
    void updateCurrentTime(int milliseconds) override;
    QVector4D m_frame, m_target, m_displacement, m_initialVelocity, m_velocity;
    double m_omega = 0, m_decay = 0, m_frequency = 0;
    int m_duration = 0;
};
