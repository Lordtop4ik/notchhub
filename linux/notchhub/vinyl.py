"""Turntable shared by the collapsed notch and the Nook player."""

import math
import time

from PyQt6.QtCore import QPointF, QRectF, Qt, QTimer
from PyQt6.QtGui import QColor, QConicalGradient, QLinearGradient, QPainter, QPen, QPixmap
from PyQt6.QtWidgets import QWidget

from .appearance import rounded_cover


def _ease(value: float) -> float:
    x = max(0.0, min(1.0, value))
    return x * x * (3 - 2 * x)


def _grooves() -> QPixmap:
    texture = QPixmap(222, 222)
    texture.fill(Qt.GlobalColor.transparent)
    p = QPainter(texture)
    p.setRenderHint(QPainter.RenderHint.Antialiasing)
    p.scale(3, 3)
    center = QPointF(37, 37)
    sheen = QConicalGradient(center, 20)
    for i, shade in enumerate((16, 25, 82, 27, 16, 25, 82, 27, 16)):
        sheen.setColorAt(i / 8, QColor(shade, shade, shade + 2))
    p.setBrush(sheen)
    p.setPen(QPen(QColor("#5a5a60"), 0.6))
    p.drawEllipse(center, 36.6, 36.6)
    p.setBrush(Qt.BrushStyle.NoBrush)
    p.setPen(QPen(QColor(0, 0, 0, 155), 0.45))
    for i in range(12):
        radius = 27 + i * 0.8
        p.drawEllipse(center, radius, radius)
    p.end()
    return texture


class VinylWidget(QWidget):
    def __init__(self, parent: QWidget) -> None:
        super().__init__(parent)
        self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        self.accent = QColor("#0a84ff")
        self._texture = _grooves()
        self._cover = self._previous = QPixmap()
        self._track = None
        self._playing = False
        self._progress = self._angle = 0.0
        self._started = None
        self._last = time.monotonic()
        self._direction = self._incoming = 1
        self._skip = None
        self._timer = QTimer(self)
        self._timer.setInterval(16)
        self._timer.timeout.connect(self._tick)
        self.hide()

    def set_cover(self, cover: QPixmap) -> None:
        self._cover = rounded_cover(cover, 50, 25) if not cover.isNull() else QPixmap()
        self.update()

    def skip(self, direction: int) -> None:
        self._skip = (self._track, direction, time.monotonic())

    def set_media(self, state) -> None:
        track = (state.bus_name, state.track_id, state.title, state.artist) if state.active else None
        if track != self._track:
            now = time.monotonic()
            if self._track and track and self.isVisible():
                direction = 1
                if self._skip and self._skip[0] == self._track and now - self._skip[2] < 4:
                    direction = self._skip[1]
                if self._started is None or now - self._started >= 0.84:
                    self._started = now
                    self._previous = self._cover
                    self._direction = direction
                self._incoming = direction
            self._skip = None
            self._track = track
        self._playing = state.active and state.playing
        self._progress = state.progress
        self._sync_timer()
        self.update()

    def _sync_timer(self):
        if self.isVisible() and (self._playing or self._started is not None):
            if not self._timer.isActive():
                self._last = time.monotonic()
                self._timer.start()
        else:
            self._timer.stop()

    def showEvent(self, event):
        super().showEvent(event)
        self._sync_timer()

    def hideEvent(self, event):
        self._timer.stop()
        self._started = None
        self._previous = QPixmap()
        super().hideEvent(event)

    def _tick(self):
        now = time.monotonic()
        if self._playing:
            self._angle = (self._angle + math.degrees(2.4 * (now - self._last))) % 360
        self._last = now
        if self._started is not None and now - self._started >= 1.68:
            self._started = None
            self._previous = QPixmap()
            self._sync_timer()
        self.update()

    def paintEvent(self, event):
        t = time.monotonic() - self._started if self._started is not None else 2
        lift = _ease(t / 0.42) - _ease((t - 1.22) / 0.46) if self._playing else 1
        offset = (self._direction * _ease((t - 0.37) / 0.47) if t < 0.84
                  else self._incoming * (_ease((t - 0.84) / 0.45) - 1))
        cover = self._previous if t < 0.84 else self._cover
        p = QPainter(self)
        p.setRenderHints(QPainter.RenderHint.Antialiasing | QPainter.RenderHint.SmoothPixmapTransform)
        p.scale(self.width() / 90, self.height() / 76)
        p.setPen(QPen(QColor("#404040"), 0.6))
        p.setBrush(QColor("#171717"))
        p.drawEllipse(QRectF(0, 1, 74, 74))
        p.save()
        p.setClipRect(QRectF(0, 1, 74, 74))
        p.translate(37, 38 + offset * 78)
        p.save()
        p.rotate(self._angle)
        p.drawPixmap(QRectF(-37, -37, 74, 74), self._texture, QRectF(self._texture.rect()))
        p.restore()
        p.setPen(QPen(QColor("#aaaaaa"), 0.5))
        p.setBrush(self.accent if cover.isNull() else QColor("#090909"))
        p.drawEllipse(QPointF(), 26, 26)
        if cover.isNull():
            font = p.font()
            font.setPixelSize(26)
            p.setFont(font)
            p.setPen(Qt.GlobalColor.white)
            p.drawText(QRectF(-25, -25, 50, 50), Qt.AlignmentFlag.AlignCenter, "♪")
        else:
            p.drawPixmap(-25, -25, cover)
        p.restore()
        p.translate(81, 15)
        p.rotate(math.degrees(0.225 + self._progress * 0.085 - 0.39 * lift))
        steel = QLinearGradient(-3, 0, 3, 0)
        for pos, color in ((0, "#666669"), (0.45, "#ffffff"), (1, "#454549")):
            steel.setColorAt(pos, QColor(color))
        p.setBrush(steel)
        p.setPen(Qt.PenStyle.NoPen)
        p.drawRoundedRect(QRectF(-1.5, -10, 3, 45), 1.5, 1.5)
        p.drawEllipse(QPointF(), 5, 5)
        p.translate(0, 32)
        p.rotate(29)
        p.drawRoundedRect(QRectF(-3, 0, 6, 12), 1, 1)
        p.fillRect(QRectF(-3, 10, 6, 3), QColor("#ff6142"))
        p.end()
