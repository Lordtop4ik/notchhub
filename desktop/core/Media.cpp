#include "Media.h"
#include "Artwork.h"
#include <QBuffer>
#include <QFutureWatcher>
#include <QImageReader>
#include <QNetworkReply>
#include <QtConcurrent/QtConcurrentRun>

QString Track::identity() const
{
    return owner + QChar(0x1f) + id + QChar(0x1f) + title + QChar(0x1f) + artist;
}

Media::Media(Artwork *provider) : m_provider(provider)
{
    m_grace.setSingleShot(true);
    m_grace.setInterval(8000);
    connect(&m_grace, &QTimer::timeout, this, [this] { setLive(false); });
}

void Media::setLive(bool on)
{
    if (on == m_live) return;
    m_live = on;
    emit liveChanged();
}

void Media::update(Track value)
{
    if (value.owner.isEmpty()) return;
    if (value.title.isEmpty() && !value.playing) {
        remove(value.owner);
        return;
    }
    auto &session = m_players[value.owner];
    if (!session.priority || (!session.value.playing && value.playing))
        session.priority = ++m_serial;
    session.value = std::move(value);
    session.clock.start();
    select();
}

void Media::remove(const QString &owner)
{
    if (m_players.remove(owner))
        select();
}

void Media::select()
{
    const Session *winner = nullptr;
    for (const auto &session : std::as_const(m_players)) {
        if (!winner || std::pair(session.value.playing, session.priority)
                        > std::pair(winner->value.playing, winner->priority))
            winner = &session;
    }
    const auto t = winner ? winner->value : Track{};
    const auto key = winner ? t.identity() : QString{};
    const bool switched = m_currentKey != key;
    const bool backward = m_skip.isValid() && m_skip.elapsed() < 2500
                          && m_skipKey == m_currentKey && t.owner == m_owner && m_previous;
    m_owner = t.owner;
    m_currentKey = key;
    if (!winner || t.playing) {
        m_grace.stop();
        setLive(t.playing);
    } else if (m_live && !m_grace.isActive()) {
        m_grace.start();
    }
    if (switched || m_url != t.artwork || m_image != t.image)
        loadCover(t);
    emit changed();
    if (switched) {
        m_skip.invalidate();
        emit trackChanged(backward);
    }
}

QVariantMap Media::track() const
{
    const auto t = m_players.value(m_owner).value;
    return {{"owner", t.owner}, {"key",m_currentKey}, {"title",t.title},
            {"artist",t.artist.isEmpty() ? t.album : t.artist}, {"playing",t.playing},
            {"duration",t.durationMs}, {"toggle",!m_owner.isEmpty() && t.canToggle},
            {"previous",!m_owner.isEmpty() && t.canPrevious}, {"next",!m_owner.isEmpty() && t.canNext},
            {"seek",t.canSeek && t.durationMs > 0}};
}

qint64 Media::position() const
{
    auto it = m_players.constFind(m_owner);
    if (it == m_players.cend()) return 0;
    return qBound(qint64(0), it->value.positionMs + (it->value.playing ? it->clock.elapsed() : 0),
                  qMax(qint64(0), it->value.durationMs));
}

void Media::control(const QString &action, double fraction)
{
    const auto t = m_players.value(m_owner).value;
    if (m_owner.isEmpty() || (action != "raise" && !track().value(action).toBool()))
        return;
    qint64 ms = 0;
    if (action == "seek") {
        ms = qRound64(qBound(0., fraction, 1.) * t.durationMs);
    } else if (action == "previous" || action == "next") {
        m_previous = action == "previous";
        m_skipKey = m_currentKey;
        m_skip.start();
    } else if (action != "toggle" && action != "raise") {
        return;
    }
    emit command(t.owner, t.id, action, ms);
}

void Media::loadCover(const Track &t)
{
    const auto revision = ++m_revision;
    if (m_request) m_request->abort();
    m_url = t.artwork;
    m_image = t.image;
    if (!m_cover.isEmpty()) {
        m_cover.clear();
        emit coverChanged();
    }
    if (!m_image.isEmpty()) {
        decode(revision, m_image);
    } else if (m_url.isLocalFile()) {
        decode(revision, {}, m_url.toLocalFile());
    } else if (m_url.scheme() == "https") {
        QNetworkRequest request(m_url);
        request.setTransferTimeout(8000);
        auto *reply = m_network.get(request);
        m_request = reply;
        connect(reply, &QNetworkReply::readyRead, reply, [reply] {
            if (reply->bytesAvailable() > 8 * 1024 * 1024) reply->abort();
        });
        connect(reply, &QNetworkReply::finished, this, [this, revision, reply] {
            reply->deleteLater();
            if (revision == m_revision && reply->error() == QNetworkReply::NoError)
                decode(revision, reply->readAll());
        });
    }
}

void Media::decode(quint64 revision, QByteArray bytes, QString file)
{
    auto *watcher = new QFutureWatcher<QImage>(this);
    connect(watcher, &QFutureWatcher<QImage>::finished, this, [this, watcher, revision] {
        watcher->deleteLater();
        if (revision != m_revision || watcher->result().isNull()) return;
        m_cover = m_provider->add(watcher->result());
        emit coverChanged();
    });
    watcher->setFuture(QtConcurrent::run([file, bytes] {
        QBuffer buffer;
        buffer.setData(bytes);
        buffer.open(QIODevice::ReadOnly);
        QImageReader reader;
        if (file.isEmpty()) reader.setDevice(&buffer);
        else reader.setFileName(file);
        reader.setAutoTransform(true);
        const auto size = reader.size();
        if (!size.isValid() || size.width() > 16384 || size.height() > 16384) return QImage{};
        reader.setScaledSize(size.scaled(320,320,Qt::KeepAspectRatio));
        return reader.read();
    }));
}
