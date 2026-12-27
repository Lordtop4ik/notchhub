"""Notifications tab widget for NotchHub Linux."""

from __future__ import annotations

from PyQt6.QtCore import Qt
from PyQt6.QtWidgets import (
    QFrame,
    QHBoxLayout,
    QLabel,
    QPushButton,
    QScrollArea,
    QVBoxLayout,
    QWidget,
)

from .localization import tr
from .notifications import NotificationItem, NotificationMonitor


class _NotificationCard(QFrame):
    def __init__(self, item: NotificationItem, on_remove) -> None:
        super().__init__()
        border = "#ff453a" if item.urgency == 2 else "#2e2e36"
        bg = "#1e1e24" if item.read else "#24242d"
        self.setStyleSheet(
            f"_NotificationCard {{ background: {bg}; border: 1px solid {border}; border-radius: 10px; }}"
        )
        root = QVBoxLayout(self)
        root.setContentsMargins(10, 7, 8, 7)
        root.setSpacing(2)

        top = QHBoxLayout()
        top.setSpacing(6)
        app_lbl = QLabel(item.app_name)
        app_lbl.setTextFormat(Qt.TextFormat.PlainText)
        app_lbl.setStyleSheet("color: #8e8e98; font-size: 10px; font-weight: 600; border: none; background: transparent;")
        time_lbl = QLabel(item.time_text)
        time_lbl.setStyleSheet("color: #6e6e78; font-size: 10px; border: none; background: transparent;")
        close_btn = QPushButton("×")
        close_btn.setFixedSize(18, 18)
        close_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        close_btn.setStyleSheet(
            "QPushButton { background: transparent; color: #8e8e98; border: none; border-radius: 9px; font-size: 13px; }"
            "QPushButton:hover { background: #363642; color: #ffffff; }"
        )
        close_btn.clicked.connect(lambda: on_remove(item.id))

        top.addWidget(app_lbl)
        top.addStretch(1)
        top.addWidget(time_lbl)
        top.addWidget(close_btn)
        root.addLayout(top)

        summary_lbl = QLabel(item.summary)
        summary_lbl.setTextFormat(Qt.TextFormat.PlainText)
        summary_lbl.setWordWrap(True)
        summary_lbl.setStyleSheet("color: #f4f4f6; font-size: 12px; font-weight: 600; border: none; background: transparent;")
        root.addWidget(summary_lbl)

        if item.body:
            body_text = item.body if len(item.body) <= 180 else item.body[:179] + "…"
            body_lbl = QLabel(body_text)
            body_lbl.setTextFormat(Qt.TextFormat.PlainText)
            body_lbl.setWordWrap(True)
            body_lbl.setStyleSheet("color: #b6b6bf; font-size: 11px; border: none; background: transparent;")
            root.addWidget(body_lbl)


class NotificationsTabWidget(QWidget):
    """Scrollable list of recently captured desktop notifications."""

    def __init__(self, monitor: NotificationMonitor, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self._monitor = monitor
        self._language = "en"

        root = QVBoxLayout(self)
        root.setContentsMargins(2, 0, 2, 0)
        root.setSpacing(6)

        hdr = QHBoxLayout()
        self._title = QLabel("Notifications")
        self._title.setStyleSheet("color: #f4f4f6; font-size: 12px; font-weight: 600;")
        self._count = QLabel("")
        self._count.setStyleSheet("color: #8e8e98; font-size: 11px;")
        self._clear_btn = QPushButton("Clear")
        self._clear_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        self._clear_btn.setStyleSheet(
            "QPushButton { background: #26262e; color: #d3d3da; border: none; border-radius: 8px;"
            "padding: 3px 10px; font-size: 11px; }"
            "QPushButton:hover { background: #363642; color: #ffffff; }"
            "QPushButton:disabled { color: #606068; }"
        )
        self._clear_btn.clicked.connect(self._monitor.clear)

        hdr.addWidget(self._title)
        hdr.addWidget(self._count)
        hdr.addStretch(1)
        hdr.addWidget(self._clear_btn)
        root.addLayout(hdr)

        self._scroll = QScrollArea()
        self._scroll.setWidgetResizable(True)
        self._scroll.setStyleSheet(
            "QScrollArea { background: transparent; border: none; }"
            "QScrollBar:vertical { width: 6px; background: transparent; }"
            "QScrollBar::handle:vertical { background: #3a3a44; border-radius: 3px; }"
        )
        self._container = QWidget()
        self._container.setStyleSheet("background: transparent;")
        self._list_lay = QVBoxLayout(self._container)
        self._list_lay.setContentsMargins(0, 0, 4, 0)
        self._list_lay.setSpacing(6)
        self._scroll.setWidget(self._container)
        root.addWidget(self._scroll, 1)

        self._empty = QLabel("No notifications yet")
        self._empty.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self._empty.setStyleSheet("color: #8e8e98; font-size: 12px;")

        self._monitor.notifications_changed.connect(self.refresh)
        self.refresh()

    def set_language(self, language: str) -> None:
        self._language = language
        self._title.setText(tr("Notifications", language))
        self._clear_btn.setText(tr("Clear", language))
        self._empty.setText(tr("No notifications yet", language))
        self.refresh()

    def refresh(self) -> None:
        while self._list_lay.count():
            child = self._list_lay.takeAt(0)
            widget = child.widget()
            if widget is not None and widget is not self._empty:
                widget.deleteLater()

        items = self._monitor.items
        self._clear_btn.setEnabled(bool(items))
        self._count.setText(f"· {len(items)}" if items else "")

        if not items:
            self._empty.show()
            self._list_lay.addWidget(self._empty, 1)
            return

        self._empty.hide()
        for item in items:
            self._list_lay.addWidget(_NotificationCard(item, self._monitor.remove))
        self._list_lay.addStretch(1)
