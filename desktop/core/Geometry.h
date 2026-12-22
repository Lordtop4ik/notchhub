#pragma once
#include <QPainterPath>
#include <QRect>

namespace Geometry {
QRect window(const QRect &available, int topOffset);
QPainterPath island(const QRectF &rect, double top, double bottom);
}
