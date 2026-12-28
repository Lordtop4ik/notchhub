#include "Geometry.h"

QRect Geometry::window(const QRect &available, int topOffset)
{
    const int width = qMin(980, available.width());
    const int height = qMin(254, available.height());
    const int dy = qBound(0, topOffset, available.height() - height);
    return {available.x() + (available.width() - width) / 2, available.y() + dy, width, height};
}

// Same four quadratic corners as NotchShape. The input mask follows the visible
// frame even while an interrupted spring is returning to its previous target.
QPainterPath Geometry::island(const QRectF &r, double top, double bottom)
{
    const qreal t = qMin(top, qMin(r.width() / 4, r.height() / 2));
    const qreal b = qMin(bottom, qMin(r.width() / 2, r.height() / 2));
    QPainterPath p(r.topLeft());
    p.quadTo(r.left()+t, r.top(), r.left()+t, r.top()+t);
    p.lineTo(r.left()+t, r.bottom()-b);
    p.quadTo(r.left()+t, r.bottom(), r.left()+t+b, r.bottom());
    p.lineTo(r.right()-t-b, r.bottom());
    p.quadTo(r.right()-t, r.bottom(), r.right()-t, r.bottom()-b);
    p.lineTo(r.right()-t, r.top()+t);
    p.quadTo(r.right()-t, r.top(), r.right(), r.top());
    p.closeSubpath();
    return p;
}
