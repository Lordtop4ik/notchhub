#pragma once
#include <QElapsedTimer>
#include <QImage>
#include <QMap>
#include <QNetworkAccessManager>
#include <QPointer>
#include <QTimer>

struct Track {
    QString owner, id, title, artist, album;
    QUrl artwork;
    QByteArray image;
    qint64 positionMs = 0, durationMs = 0;
    bool playing = false, canToggle = true, canPrevious = true, canNext = true, canSeek = false;
    QString identity() const;
};

class Artwork;

class Media final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantMap track READ track NOTIFY changed)
    Q_PROPERTY(bool live READ live NOTIFY liveChanged)
    Q_PROPERTY(QString cover READ cover NOTIFY coverChanged)
public:
    explicit Media(Artwork *provider);
    void update(Track track);
    void remove(const QString &owner);
    QVariantMap track() const;
    bool live() const { return m_live; }
    QString cover() const { return m_cover; }
    Q_INVOKABLE qint64 position() const;
    Q_INVOKABLE void control(const QString &action, double fraction = 0);
signals:
    void refreshRequested();
    void changed();
    void coverChanged();
    void liveChanged();
    void trackChanged(bool previous);
    void command(const QString &owner, const QString &id, const QString &action, qint64 positionMs);
private:
    struct Session { Track value; QElapsedTimer clock; quint64 priority; };
    QMap<QString, Session> m_players;
    QString m_owner, m_currentKey, m_cover;
    QUrl m_url;
    QByteArray m_image;
    QNetworkAccessManager m_network;
    QPointer<QNetworkReply> m_request;
    QTimer m_grace;
    QElapsedTimer m_skip;
    QString m_skipKey;
    Artwork *m_provider;
    quint64 m_serial = 0, m_revision = 0;
    bool m_live = false, m_previous = false;
    void select();
    void loadCover(const Track &track);
    void decode(quint64 revision, QByteArray bytes, QString file = {});
    void setLive(bool on);
};
