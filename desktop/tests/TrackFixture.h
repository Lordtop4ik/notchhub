#pragma once
#include <QBuffer>
#include <QPainter>

inline QByteArray illustration(bool night)
{
    QImage cover(256,256,QImage::Format_RGB32);
    QPainter paint(&cover);
    paint.setRenderHint(QPainter::Antialiasing);
    QLinearGradient sky(0,0,0,220);
    sky.setColorAt(0, QColor(night ? "#172455" : "#c64438"));
    sky.setColorAt(0.65, QColor(night ? "#5b9dd2" : "#ffc767"));
    sky.setColorAt(1, QColor("#fce9cf"));
    paint.fillRect(cover.rect(),sky);
    paint.setPen(Qt::NoPen);
    paint.setBrush(QColor(night ? "#defaff" : "#fff3ad"));
    paint.drawEllipse(night ? 52 : 110,38,86,86);
    paint.setBrush(QColor(night ? "#305489" : "#944039"));
    paint.drawPolygon(QPolygon{{0,142},{55,93},{90,135},{166,76},{256,139},{256,256},{0,256}});
    paint.setBrush(QColor(night ? "#101932" : "#29192f"));
    paint.drawPolygon(QPolygon{{0,110},{122,189},{219,121},{256,140},{256,256},{0,256}});
    paint.end();
    QBuffer bytes;
    bytes.open(QIODevice::WriteOnly);
    cover.save(&bytes, "PNG");
    return bytes.data();
}
