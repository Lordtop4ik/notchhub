#include "Artwork.h"
#include <QPainter>
#include <QPainterPath>

static QImage grooves()
{
    QImage pix(296, 296, QImage::Format_ARGB32_Premultiplied);
    pix.fill(Qt::transparent);
    QPainter p(&pix);
    p.setRenderHint(QPainter::Antialiasing);
    p.scale(4,4);
    const QPointF c(37,37);
    QConicalGradient gradient(c, 14);
    const int shades[]{15,36,18,97,36,15,36,15,36,15,92,33,15,41,15};
    for (int i = 0; i < 15; ++i)
        gradient.setColorAt(i/14.0, QColor(shades[i],shades[i],shades[i]));
    p.setPen(Qt::NoPen);
    p.setBrush(gradient);
    p.drawEllipse(c,36.8,36.8);
    p.setBrush(Qt::NoBrush);
    p.setPen(QPen(QColor(0,0,0,153),0.26));
    for (double r = 27; r <= 36; r += 0.62)
        p.drawEllipse(c,r,r);
    for (double r : {27.4,31.2,35.0}) {
        p.setPen(QPen(Qt::black,0.65));
        p.drawEllipse(c,r,r);
        p.setPen(QPen(QColor(255,255,255,72),0.24));
        p.drawEllipse(c,r+0.4,r+0.4);
    }
    p.setPen(QPen(QColor(255,255,255,115),0.5));
    p.drawEllipse(c,36.6,36.6);
    p.setPen(QPen(QColor(255,255,255,184),0.6));
    for (int angle : {0,120,240})
        p.drawArc(QRectF(1,1,72,72), angle*16, 9*16);
    return pix;
}

// Blur a small premultiplied texture once per cover. Each pass is separable,
// so the cost is independent of the screen DPI and the record's rotation.
static QImage soften(const QImage &input, bool vertical)
{
    constexpr int radius = 5, count = 2*radius + 1;
    QImage output(input.size(),input.format());
    const int side = input.width();
    for (int line = 0; line < side; ++line) {
        int r = 0, g = 0, b = 0, a = 0;
        auto accumulate = [&](int pos, int sign) {
            if (pos < 0 || pos >= side) return;
            QRgb pixel = vertical ? input.pixel(line,pos) : input.pixel(pos,line);
            r += sign*qRed(pixel); g += sign*qGreen(pixel);
            b += sign*qBlue(pixel); a += sign*qAlpha(pixel);
        };
        for (int i = 0; i < radius; ++i) accumulate(i,1);
        for (int i = 0; i < side; ++i) {
            accumulate(i+radius,1);
            output.setPixel(vertical ? line : i,vertical ? i : line,
                            qRgba(r/count,g/count,b/count,a/count));
            accumulate(i-radius,-1);
        }
    }
    return output;
}

static QImage edgeGlow(const QImage &source, bool circular)
{
    QImage glow(104,104,QImage::Format_ARGB32_Premultiplied);
    glow.fill(Qt::transparent);
    const int side = qMin(source.width(),source.height());
    const QRectF target(17,17,70,70);
    const qreal radius = circular ? 35 : 14;
    QPainterPath edge;
    edge.addRoundedRect(target,radius,radius);
    edge.addRoundedRect(target.adjusted(11,11,-11,-11),radius-11,radius-11);
    QPainter paint(&glow);
    paint.setRenderHint(QPainter::Antialiasing);
    paint.setRenderHint(QPainter::SmoothPixmapTransform);
    paint.setClipPath(edge);
    paint.drawImage(target,source,QRectF((source.width()-side)/2,(source.height()-side)/2,side,side));
    paint.end();
    for (int i = 0; i < 3; ++i) glow = soften(soften(glow,false),true);
    return glow;
}

Artwork::Artwork() : QQuickImageProvider(QQuickImageProvider::Image) {}

QString Artwork::add(const QImage &image)
{
    QMutexLocker lock(&m_mutex);
    const auto key = QString::number(++m_next);
    m_cache.insert(key, new QImage(image));
    return "image://artwork/" + key;
}

QImage Artwork::requestImage(const QString &id, QSize *size, const QSize &requested)
{
    Q_UNUSED(requested)
    if (id == "grooves") {
        static const QImage texture = grooves();
        *size = texture.size();
        return texture;
    }
    QImage source;
    {
        QMutexLocker lock(&m_mutex);
        if (auto *image = m_cache.object(id.section('/',0,0)))
            source = *image;
    }
    if (source.isNull())
        return {};
    if (id.section('/',1,1) == "glow") {
        const auto texture = edgeGlow(source,id.endsWith("/vinyl"));
        *size = texture.size();
        return texture;
    }
    const int side = qMin(source.width(), source.height());
    const qreal radius = qBound(0., id.section('/',1,1).toDouble(), 0.5) * side;
    *size = QSize(side, side);
    QImage pix(*size, QImage::Format_ARGB32_Premultiplied);
    pix.fill(Qt::transparent);
    QPainter p(&pix);
    p.setRenderHint(QPainter::Antialiasing);
    QPainterPath clip;
    clip.addRoundedRect(QRectF(pix.rect()), radius, radius);
    p.setClipPath(clip);
    p.drawImage((side-source.width())/2, (side-source.height())/2, source);
    return pix;
}
