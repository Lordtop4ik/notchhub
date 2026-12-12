"""Animated audio visualizer widget with 4 NotchHub styles."""

from __future__ import annotations

import math
from PyQt6.QtCore import Qt, QTimer
from PyQt6.QtGui import QColor, QPainter, QPainterPath, QPen
from PyQt6.QtWidgets import QWidget


class AudioVisualizerWidget(QWidget):
    """Compact animated visualizer (bars, wave, spectrograph, circle)."""

    def __init__(self, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.setFixedSize(36, 18)
        self._playing = False
        self._style = "bars"
        self._colored = True
        self._phase = 0.0

        self._timer = QTimer(self)
        self._timer.setInterval(50)
        self._timer.timeout.connect(self._tick)

    def set_config(self, style: str, colored: bool) -> None:
        self._style = style
        self._colored = colored
        self.update()

    def set_playing(self, playing: bool) -> None:
        if self._playing == playing:
            return
        self._playing = playing
        if playing:
            self._timer.start()
        else:
            self._timer.stop()
        self.update()

    def _tick(self) -> None:
        self._phase += 0.28
        self.update()

    def paintEvent(self, event) -> None:  # noqa: N802
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        w = self.width()
        h = self.height()

        accent = QColor("#30d158") if self._colored else QColor("#ffffff")
        secondary = QColor("#64d2ff") if self._colored else QColor("#bbbbbb")

        if not self._playing:
            # Subtle idle dots
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(QColor(255, 255, 255, 70))
            for i in range(4):
                x = 6 + i * 7
                p.drawEllipse(x, h // 2 - 1, 3, 3)
            return

        if self._style == "wave":
            path = QPainterPath()
            mid = h / 2.0
            for x in range(2, w - 2):
                t = (x / w) * 2.0 * math.pi + self._phase
                y = mid + math.sin(t) * (h * 0.32) * math.cos(self._phase * 0.4)
                if x == 2:
                    path.moveTo(x, y)
                else:
                    path.lineTo(x, y)
            p.setPen(QPen(accent, 2.0, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
            p.drawPath(path)

        elif self._style == "circle":
            cx, cy = w / 2.0, h / 2.0
            r = 4.0 + 3.0 * (0.5 + 0.5 * math.sin(self._phase * 1.4))
            p.setPen(QPen(accent, 1.8))
            p.setBrush(Qt.BrushStyle.NoBrush)
            p.drawEllipse(int(cx - r), int(cy - r), int(r * 2), int(r * 2))
            r2 = 2.0 + 1.5 * (0.5 + 0.5 * math.cos(self._phase * 1.8))
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(secondary)
            p.drawEllipse(int(cx - r2), int(cy - r2), int(r2 * 2), int(r2 * 2))

        elif self._style == "spectrograph":
            bars = 7
            bar_w = 2.6
            gap = 2.0
            total_w = bars * bar_w + (bars - 1) * gap
            start_x = (w - total_w) / 2.0
            p.setPen(Qt.PenStyle.NoPen)
            for i in range(bars):
                amp = 0.25 + 0.75 * abs(math.sin(self._phase * 1.1 + i * 0.75))
                bh = max(3.0, amp * (h - 4))
                x = start_x + i * (bar_w + gap)
                y = (h - bh) / 2.0
                color = accent if i % 2 == 0 else secondary
                p.setBrush(color)
                p.drawRoundedRect(int(x), int(y), int(bar_w), int(bh), 1.3, 1.3)

        else:  # "bars"
            bars = 4
            bar_w = 3.5
            gap = 3.5
            total_w = bars * bar_w + (bars - 1) * gap
            start_x = (w - total_w) / 2.0
            p.setPen(Qt.PenStyle.NoPen)
            for i in range(bars):
                amp = 0.25 + 0.75 * abs(math.sin(self._phase + i * 1.15))
                bh = max(4.0, amp * (h - 3))
                x = start_x + i * (bar_w + gap)
                y = (h - bh) / 2.0
                p.setBrush(accent if i % 2 == 0 else secondary)
                p.drawRoundedRect(int(x), int(y), int(bar_w), int(bh), 1.8, 1.8)
