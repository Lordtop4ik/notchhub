#pragma once
#include <QObject>
#include <QDate>
#include <QTimer>
#include <QVariantList>

class Profile;

class Widgets final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList timers READ timers NOTIFY timersChanged)
    Q_PROPERTY(QStringList history READ history NOTIFY historyChanged)
    Q_PROPERTY(QString agenda READ agenda NOTIFY agendaChanged)
    Q_PROPERTY(bool calendarAvailable READ calendarAvailable NOTIFY agendaChanged)
public:
    explicit Widgets(Profile &profile);
    QVariantList timers() const;
    const QStringList &history() const { return m_history; }
    QString agenda() const { return m_agenda; }
    bool calendarAvailable() const { return m_calendar; }
    Q_INVOKABLE void startTimer(int seconds);
    Q_INVOKABLE void toggle(int index);
    Q_INVOKABLE void cancel(int index);
    Q_INVOKABLE void copyHistory(int index);
    Q_INVOKABLE void clearHistory();
    Q_INVOKABLE void openDownloads();
    Q_INVOKABLE void screenshot();
    Q_INVOKABLE void loadDay(QDate date);
    void update(qint64 now);
    void enableClipboard();
signals:
    void timersChanged();
    void finished();
    void historyChanged();
    void agendaChanged();
private:
    struct Countdown { qint64 deadline; qint64 remaining; };
    QList<Countdown> m_timers;
    QTimer m_tick;
    Profile &m_profile;
    QStringList m_history;
    QString m_agenda;
    bool m_calendar = false;
    quint64 m_serial = 0;
};
