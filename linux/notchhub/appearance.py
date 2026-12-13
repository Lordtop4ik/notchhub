"""Shared high-resolution artwork and monochrome controls for the notch."""

from PyQt6.QtCore import QPointF, QRectF, QSize, Qt
from PyQt6.QtGui import QColor, QIcon, QPainter, QPainterPath, QPen, QPixmap, QPolygonF


ACCENTS = {"Blue": "#0a84ff", "Indigo": "#5e5ce6", "Purple": "#bf5af2",
           "Pink": "#ff375f", "Mint": "#63e6e2", "Amber": "#ff9f0a"}


def music_accent(source: str, theme: str) -> QColor:
    if source == "spotify":
        return QColor("#30d158")
    if source == "youtube":
        return QColor("#ff453a")
    return QColor(ACCENTS.get(theme, ACCENTS["Blue"]))


def rounded_cover(source: QPixmap, size: int, radius: int) -> QPixmap:
    result = QPixmap(size * 2, size * 2)
    result.setDevicePixelRatio(2)
    result.fill(Qt.GlobalColor.transparent)
    painter = QPainter(result)
    painter.setRenderHint(QPainter.RenderHint.Antialiasing)
    painter.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform)
    bounds = QRectF(0, 0, size, size)
    clip = QPainterPath()
    clip.addRoundedRect(bounds, radius, radius)
    painter.setClipPath(clip)
    w, h = source.width(), source.height()
    side = min(w, h)
    painter.drawPixmap(bounds, source, QRectF((w - side) / 2, (h - side) / 2, side, side))
    painter.end()
    return result


def symbol_pixmap(name: str, size: int = 16) -> QPixmap:
    pixmap = QPixmap(size * 2, size * 2)
    pixmap.setDevicePixelRatio(2)
    pixmap.fill(Qt.GlobalColor.transparent)
    p = QPainter(pixmap)
    p.setRenderHint(QPainter.RenderHint.Antialiasing)
    p.scale(size / 20, size / 20)
    color = QColor("#78e3cc" if name == "locked" else "#f2f2f7")
    p.setPen(QPen(color, 1.9, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
    if name == "battery":
        p.drawRoundedRect(QRectF(1, 5, 15, 10), 2, 2)
        p.drawLine(19, 9, 19, 11)
    elif name in ("volume", "muted"):
        p.drawPolygon(QPolygonF([QPointF(2, 7), QPointF(5, 7), QPointF(10, 3),
                                QPointF(10, 17), QPointF(5, 13), QPointF(2, 13)]))
        if name == "volume":
            for radius in (5, 8):
                p.drawArc(QRectF(10 - radius, 10 - radius, radius * 2, radius * 2), -640, 1280)
        else:
            p.drawLine(14, 8, 18, 12)
            p.drawLine(14, 12, 18, 8)
    elif name == "collapse":
        p.drawPolyline(QPolygonF([QPointF(4, 13), QPointF(10, 7), QPointF(16, 13)]))
    elif name in ("locked", "unlocked"):
        p.drawRoundedRect(QRectF(4, 9, 12, 9), 2, 2)
        p.drawArc(QRectF(6, 2, 8, 10), 0, 180 * 16)
        p.drawLine(6, 7, 6, 9)
        if name == "locked":
            p.drawLine(14, 7, 14, 9)
    elif name == "settings":
        p.translate(10, 10)
        p.drawEllipse(QPointF(), 6.5, 6.5)
        p.drawEllipse(QPointF(), 2.4, 2.4)
        for _ in range(8):
            p.drawLine(0, 7, 0, 9)
            p.rotate(45)
    else:
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(color)
        if name == "pause":
            for x in (4, 12):
                p.drawRoundedRect(QRectF(x, 2, 4, 16), 1.2, 1.2)
        elif name == "play":
            p.drawPolygon(QPolygonF([QPointF(4, 1), QPointF(19, 10), QPointF(4, 19)]))
        else:
            if name == "previous":
                p.translate(20, 0)
                p.scale(-1, 1)
            for x in (1, 10):
                p.drawPolygon(QPolygonF([QPointF(x, 3), QPointF(x + 10, 10), QPointF(x, 17)]))
    p.end()
    return pixmap


def set_symbol(button, name: str, size: int = 16) -> None:
    button.setIcon(QIcon(symbol_pixmap(name, size)))
    button.setIconSize(QSize(size, size))
    button.setAccessibleName(button.toolTip())
