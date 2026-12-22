#pragma once
#include <QQuickImageProvider>
#include <QMutex>
#include <QCache>

class Artwork final : public QQuickImageProvider {
public:
    Artwork();
    QString add(const QImage &image);
    QImage requestImage(const QString &id, QSize *size, const QSize &requested) override;
private:
    QMutex m_mutex;
    QCache<QString, QImage> m_cache{12};
    quint64 m_next = 0;
};
