"""Animated audio visualizer widget with 4 NotchHub styles."""

from __future__ import annotations

import math
import time
from PyQt6.QtCore import QPointF, QRectF, Qt, QTimer
from PyQt6.QtGui import QColor, QLinearGradient, QPainter, QPainterPath, QPen
from PyQt6.QtWidgets import QWidget


class AudioVisualizerWidget(QWidget):
    """Compact animated visualizer (bars, wave, spectrograph, circle)."""

    def __init__(self, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setFixedSize(36, 18)
        self._playing = False
        self._style = "spectrograph"
        self._colored = True
        self._accent = QColor("#0a84ff")

        self._timer = QTimer(self)
        self._timer.setInterval(33)
        self._timer.timeout.connect(self.update)

    def set_config(self, style: str, colored: bool) -> None:
        self._style = style
        self._colored = colored
        self.update()

    def set_playing(self, playing: bool, accent: QColor) -> None:
        self._accent = accent
        self._playing = playing
        if playing and self.isVisible():
            if not self._timer.isActive():
                self._timer.start()
        else:
            self._timer.stop()
        self.update()

    def hideEvent(self, event):
        self._timer.stop()

    def showEvent(self, event):
        if self._playing:
            self._timer.start()

    def paintEvent(self, event) -> None:
        if not self._playing:
            return
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        p.translate(self.width() / 2, self.height() / 2)
        p.setPen(Qt.PenStyle.NoPen)
        color = self._accent if self._colored else QColor(255, 255, 255, 217)
        t = time.monotonic()
        height = 13
        if self._style == "wave":
            path = QPainterPath()
            for i in range(21):
                u = i / 20
                x = (u - 0.5) * 20.8
                y = math.sin(u * 8 + t * 6.5) * math.sin(u * math.pi) * height * 0.36
                if i == 0:
                    path.moveTo(x, y)
                else:
                    path.lineTo(x, y)
            p.setPen(QPen(color, 2, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
            p.drawPath(path)
        elif self._style == "circle":
            radius = height * (0.86 + 0.14 * math.sin(t * 5.5)) / 2
            p.setBrush(color)
            p.setOpacity(0.28)
            p.drawEllipse(QPointF(), radius, radius)
            p.setOpacity(1)
            p.drawEllipse(QPointF(), height * 0.23, height * 0.23)
        else:
            classic = self._style == "bars"
            width, gap = (2.6, 2.5) if classic else (2.2, 2)
            for i, (speed, phase) in enumerate(((5.4, 0), (7.2, 1.3), (6.1, 2.6), (8, 0.7))):
                beat = t * speed * (1.35 if classic else 1)
                wave = 0.6 * math.sin(beat + phase) + 0.4 * math.cos(beat * 0.63 + phase * 1.7)
                h = 3 + (wave + 1) * (height - 3) / 2
                x = (i - 1.5) * (width + gap) - width / 2
                y = height / 2 - h if classic else -h / 2
                if classic:
                    p.setBrush(color)
                else:
                    gradient = QLinearGradient(0, y, 0, y + h)
                    fade = QColor(color)
                    fade.setAlphaF(color.alphaF() * 0.65)
                    gradient.setColorAt(0, color)
                    gradient.setColorAt(1, fade)
                    p.setBrush(gradient)
                p.drawRoundedRect(QRectF(x, y, width, h), 1, 1)
        p.end()
