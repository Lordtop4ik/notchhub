"""Main interactive Notch window with concave-ear shape, animations, and tabs."""

from __future__ import annotations

import datetime
import os
import time
from pathlib import Path

from PyQt6.QtCore import (
    QEasingCurve,
    QFileSystemWatcher,
    QStandardPaths,
    QPoint,
    QPropertyAnimation,
    QRect,
    Qt,
    QTimer,
    QUrl,
)
from PyQt6.QtGui import QColor, QPainter, QPainterPath, QPixmap
from PyQt6.QtNetwork import QNetworkAccessManager, QNetworkReply, QNetworkRequest
from PyQt6.QtWidgets import (
    QApplication,
    QHBoxLayout,
    QLabel,
    QLayout,
    QPushButton,
    QStackedWidget,
    QVBoxLayout,
    QWidget,
)

from .appearance import rounded_cover, set_symbol, symbol_pixmap
from .managers import FileTrayManager, NotesManager, TasksManager, TimerManager
from .mirror_tab import MirrorTabWidget
from .nook_tab import NookTabWidget
from .settings_dialog import SettingsDialog
from .settings_store import SettingsStore
from .system_linux import (
    DownloadMonitor,
    MediaState,
    MprisController,
    SystemHUDMonitor,
    send_desktop_notification,
)
from .tray_tab import TrayTabWidget
from .visualizer import AudioVisualizerWidget


class NotchWindow(QWidget):
    """Frameless top-center interactive notch panel."""

    CLOSED_W = 266
    CLOSED_H = 40
    EXPANDED_W = 760
    EXPANDED_H = 246

    def __init__(self, store: SettingsStore, diagnostics=None) -> None:
        super().__init__(None)
        self._store = store
        self._updater = diagnostics.updater if diagnostics else None
        runtime = os.environ.get("XDG_RUNTIME_DIR")
        self._panel_path = Path(runtime) / "notchhub-panel-color" if runtime else None
        self._panel_color = QColor("#131313")
        self._sync_panel_color()
        self._compact_header = self._screen_width() < 546
        self._expanded = False
        self._locked = False
        self._editing_text = False
        self._dragging_out = False
        self._active_tab = 0  # 0=Nook, 1=Tray, 2=Mirror
        self._drag_offset: QPoint | None = None
        self._manual_x: int | None = None
        self._media_state = MediaState()
        self._small_art_url = ""
        self._art_retry_at = None
        self._net = QNetworkAccessManager(self)

        # Window flags: frameless, always-on-top (avoid Tool flag so XWayland/Wayland DnD works)
        self.setWindowTitle("NotchHub")
        self.setWindowFlags(
            Qt.WindowType.FramelessWindowHint
            | Qt.WindowType.WindowStaysOnTopHint
        )
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground, True)
        self.setAcceptDrops(True)

        # Managers
        self._mpris = MprisController()
        self._notes = NotesManager()
        self._tasks = TasksManager()
        self._tray_mgr = FileTrayManager()
        self._timer_mgr = TimerManager(
            on_finished=lambda: send_desktop_notification("NotchHub Timer", "Time is up!")
        )
        self._dl_monitor: DownloadMonitor | None = None
        self._dl_watcher = QFileSystemWatcher(self)
        self._dl_watcher.directoryChanged.connect(self._downloads_changed)
        self._dl_dirty = False
        self._hud_monitor = SystemHUDMonitor()
        self._settings_dialog: SettingsDialog | None = None

        # Root layout
        self._root = QVBoxLayout(self)
        self._root.setSizeConstraint(QLayout.SizeConstraint.SetNoConstraint)
        self._root.setContentsMargins(22, 6, 22, 6)
        self._root.setSpacing(6)

        # 1) Closed pill bar
        self._closed_bar = self._build_closed_bar()
        self._root.addWidget(self._closed_bar)

        # 2) Expanded content area
        self._expanded_box = QWidget()
        self._expanded_box.setVisible(False)
        exp_lay = QVBoxLayout(self._expanded_box)
        exp_lay.setContentsMargins(4, 5, 4, 5)
        exp_lay.setSpacing(10)

        # Header row (Tabs + Lock + Settings + Collapse)
        hdr = QHBoxLayout()
        hdr.setSpacing(6)

        self._tab_buttons: list[QPushButton] = []
        for idx, name in enumerate(("Nook", "Tray", "Mirror")):
            b = QPushButton(name)
            b.setFixedSize(60 if self._compact_header else 72, 30)
            b.setCheckable(True)
            b.setStyleSheet(
                "QPushButton { background: transparent; color: #b6b6bf; border: none;"
                "border-radius: 15px; font-size: 13px; font-weight: 600; }"
                "QPushButton:hover { background: #303034; color: white; }"
                "QPushButton:checked { background: #f7f7fa; color: #111114; }"
            )
            b.setCursor(Qt.CursorShape.PointingHandCursor)
            b.clicked.connect(lambda _, i=idx: self.select_tab(i))
            self._tab_buttons.append(b)
            hdr.addWidget(b)

        hdr.addStretch(1)

        # Download banner pill
        self._dl_pill = QLabel()
        self._dl_pill.setVisible(False)
        self._dl_pill.setStyleSheet(
            "background: #14281b; color: #30d158; border-radius: 8px; "
            "padding: 2px 8px; font-size: 10px; font-weight: 600;"
        )
        hdr.addWidget(self._dl_pill)

        # HUD pill (battery / volume)
        self._battery_icon, self._battery_text = QLabel(), QLabel()
        self._volume_icon, self._volume_text = QLabel(), QLabel()
        self._battery_icon.setPixmap(symbol_pixmap("battery"))
        for label in (self._battery_icon, self._battery_text, self._volume_icon, self._volume_text):
            label.setStyleSheet("color: #d3d3da; font-size: 12px;")
            label.hide()
            hdr.addWidget(label)

        self._lock_btn = self._hdr_icon_btn("unlocked", "Lock notch open")
        self._lock_btn.clicked.connect(self.toggle_lock)
        settings_btn = self._hdr_icon_btn("settings", "Settings")
        settings_btn.clicked.connect(self.open_settings)
        close_btn = self._hdr_icon_btn("collapse", "Collapse")
        close_btn.clicked.connect(lambda: self.set_expanded(False, force=True))

        hdr.addWidget(self._lock_btn)
        hdr.addWidget(settings_btn)
        hdr.addWidget(close_btn)
        exp_lay.addLayout(hdr)

        # Stacked tabs
        self._stack = QStackedWidget()
        self._nook_tab = NookTabWidget(self._mpris, self._notes, self._tasks, self._timer_mgr)
        self._nook_tab.editing_changed.connect(self._on_editing_changed)
        self._nook_tab.open_tray_requested.connect(lambda: self.select_tab(1))

        self._tray_tab = TrayTabWidget(self._tray_mgr)
        if diagnostics is not None:
            self._tray_tab.files_added.connect(lambda: diagnostics.event("tray_add"))
        self._tray_tab.files_changed.connect(self._update_closed_summary)
        self._tray_tab.drag_out_changed.connect(self._on_drag_out_changed)

        self._mirror_tab = MirrorTabWidget()

        self._stack.addWidget(self._nook_tab)
        self._stack.addWidget(self._tray_tab)
        self._stack.addWidget(self._mirror_tab)
        exp_lay.addWidget(self._stack, 1)

        self._root.addWidget(self._expanded_box, 1)

        # Hover timers
        self._hover_open_timer = QTimer(self)
        self._hover_open_timer.setSingleShot(True)
        self._hover_open_timer.timeout.connect(self._on_hover_open_fire)

        self._hover_close_timer = QTimer(self)
        self._hover_close_timer.setSingleShot(True)
        self._hover_close_timer.timeout.connect(self._on_hover_close_fire)

        # Geometry animation
        self._anim = QPropertyAnimation(self, b"geometry")
        self._anim.setDuration(220)
        self._anim.setEasingCurve(QEasingCurve.Type.OutCubic)

        # Periodic polling timers
        self._media_timer = QTimer(self)
        self._media_timer.setInterval(700)
        self._media_timer.timeout.connect(self._poll_media_and_downloads)
        self._media_timer.start()

        self._clock_timer = QTimer(self)
        self._clock_timer.setInterval(1000)
        self._clock_timer.timeout.connect(self._on_one_second_tick)
        self._clock_timer.start()

        self.apply_settings()
        self.select_tab(0)
        self._snap_geometry(expanded=False, animate=False)

    # ------------------------------------------------------------------
    # Closed bar UI
    # ------------------------------------------------------------------
    def _build_closed_bar(self) -> QWidget:
        bar = QWidget()
        bar.setFixedHeight(28)
        lay = QHBoxLayout(bar)
        lay.setContentsMargins(0, 0, 0, 0)
        lay.setSpacing(6)

        # Left wing (album art or tray badge)
        self._left_badge = QPushButton("●")
        self._left_badge.setFixedSize(26, 26)
        self._left_badge.setCursor(Qt.CursorShape.PointingHandCursor)
        self._left_badge.setToolTip("Click to toggle Play/Pause or open NotchHub")
        self._left_badge.setStyleSheet(
            "QPushButton { background: #1a1a1f; color: #8e8e93; border: none; border-radius: 6px; font-size: 10px; }"
            "QPushButton:hover { background: #2c2c34; }"
        )
        self._left_badge.clicked.connect(self._on_left_wing_clicked)

        self._closed_title = QLabel("NotchHub")
        self._closed_title.setTextFormat(Qt.TextFormat.PlainText)
        self._closed_title.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self._closed_title.setStyleSheet("color: #f4f4f6; font-size: 13px; font-weight: 600;")

        # Right wing (visualizer)
        self._viz = AudioVisualizerWidget()

        lay.addWidget(self._left_badge)
        lay.addWidget(self._closed_title, 1)
        lay.addWidget(self._viz)
        return bar

    @staticmethod
    def _hdr_icon_btn(text: str, tooltip: str) -> QPushButton:
        b = QPushButton()
        b.setFixedSize(30, 30)
        b.setToolTip(tooltip)
        set_symbol(b, text)
        b.setCursor(Qt.CursorShape.PointingHandCursor)
        b.setStyleSheet(
            "QPushButton { background: rgba(255,255,255,19); border: none; border-radius: 15px; }"
            "QPushButton:hover { background: #2c2c34; color: #ffffff; }"
        )
        return b

    # ------------------------------------------------------------------
    # Painting (Concave-ear Notch shape)
    # ------------------------------------------------------------------
    def _sync_panel_color(self) -> None:
        if not self._panel_path:
            return
        try:
            color = QColor("#" + self._panel_path.read_text(encoding="ascii").strip())
        except (OSError, UnicodeError):
            color = QColor()
        if not color.isValid() or color.value() > 110:
            color = QColor("#131313")
        if color != self._panel_color:
            self._panel_color = color
            self.update()

    def paintEvent(self, event) -> None:  # noqa: N802
        p = QPainter(self)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        w = float(self.width())
        h = float(self.height())
        ear = 10.0
        radius = 28.0 if self._expanded else 16.0

        path = QPainterPath()
        # Top-left concave ear
        path.moveTo(0.0, 0.0)
        path.quadTo(ear, 0.0, ear, ear)
        # Left vertical down to bottom-left curve
        path.lineTo(ear, h - radius)
        path.quadTo(ear, h, ear + radius, h)
        # Bottom edge to bottom-right curve
        path.lineTo(w - ear - radius, h)
        path.quadTo(w - ear, h, w - ear, h - radius)
        # Right vertical up to top-right concave ear
        path.lineTo(w - ear, ear)
        path.quadTo(w - ear, 0.0, w, 0.0)
        path.closeSubpath()

        alpha = int(round(self._store.settings.glass_opacity * 255))
        p.setPen(Qt.PenStyle.NoPen)
        color = QColor(self._panel_color)
        color.setAlpha(alpha)
        p.setBrush(color)
        p.drawPath(path)

    # ------------------------------------------------------------------
    # Geometry & Expand / Collapse
    # ------------------------------------------------------------------
    @staticmethod
    def _screen_width() -> int:
        screen = QApplication.primaryScreen()
        return screen.geometry().width() if screen else 1920

    def _target_rect(self, expanded: bool) -> QRect:
        screen = QApplication.primaryScreen()
        geo = screen.geometry() if screen else QRect(0, 0, 1920, 1080)
        w = self.EXPANDED_W if expanded else self.CLOSED_W
        if expanded:
            if self._active_tab == 0 and self._dl_pill.isHidden():
                w = min(w, max(530, self._nook_tab.content_width() + 52))
            w = min(w, geo.width() - 16)
        h = self.EXPANDED_H if expanded else self.CLOSED_H
        if self._manual_x is not None:
            center_x = self._manual_x
        else:
            center_x = geo.x() + geo.width() // 2
        x = max(geo.x() + 8, min(center_x - w // 2, geo.x() + geo.width() - w - 8))
        y = geo.y() + self._store.settings.top_offset_px
        return QRect(x, y, w, h)

    def _snap_geometry(self, expanded: bool, animate: bool = True) -> None:
        rect = self._target_rect(expanded)
        self._anim.stop()
        if not animate:
            self.setGeometry(rect)
            return
        self._anim.setStartValue(self.geometry())
        self._anim.setEndValue(rect)
        self._anim.start()

    def set_expanded(self, expanded: bool, force: bool = False) -> None:
        if not expanded and not force and (self._locked or self._editing_text or self._dragging_out):
            return
        if self._expanded == expanded:
            return
        self._expanded = expanded
        self._closed_bar.setVisible(not expanded)
        self._expanded_box.setVisible(expanded)

        if expanded:
            if (
                self._store.settings.auto_open_tray_on_files
                and len(self._tray_mgr.items) > 0
                and not self._media_state.playing
            ):
                self.select_tab(1)
            elif self._active_tab == 2:
                self._mirror_tab.start_camera()
        else:
            self._mirror_tab.stop_camera()

        self._snap_geometry(expanded=expanded, animate=True)
        self.update()

    def toggle_expanded(self) -> None:
        self.set_expanded(not self._expanded, force=True)

    def select_tab(self, index: int) -> None:
        self._active_tab = index
        self._stack.setCurrentIndex(index)
        for i, btn in enumerate(self._tab_buttons):
            btn.setChecked(i == index)
        if self._expanded:
            self._snap_geometry(True)
        if self._expanded and index == 2:
            self._mirror_tab.start_camera()
        else:
            self._mirror_tab.stop_camera()

    def toggle_lock(self) -> None:
        self._locked = not self._locked
        self._lock_btn.setToolTip("Unlock auto-collapse" if self._locked else "Lock notch open")
        set_symbol(self._lock_btn, "locked" if self._locked else "unlocked")

    def open_settings(self) -> None:
        if self._settings_dialog is None:
            self._settings_dialog = SettingsDialog(self._store, self, self._updater)
            self._settings_dialog.settings_changed.connect(self.apply_settings)
        self._settings_dialog.show()
        self._settings_dialog.raise_()
        self._settings_dialog.activateWindow()

    def show_updates(self) -> None:
        self.open_settings()
        self._settings_dialog.show_updates()

    def open_updates(self) -> None:
        self.show_updates()
        self._updater.check(manual=True)

    def _downloads_changed(self, path: str) -> None:
        self._dl_dirty = True

    def apply_settings(self) -> None:
        s = self._store.settings
        if s.show_downloads_banner and self._dl_monitor is None:
            folder = QStandardPaths.writableLocation(QStandardPaths.StandardLocation.DownloadLocation)
            if folder and self._dl_watcher.addPath(folder):
                self._dl_monitor = DownloadMonitor(Path(folder))
                self._dl_dirty = True
        elif not s.show_downloads_banner and self._dl_monitor is not None:
            if self._dl_watcher.directories():
                self._dl_watcher.removePaths(self._dl_watcher.directories())
            self._dl_monitor = None
            self._dl_pill.hide()
        self._viz.set_config(s.visualizer_style, s.colored_visualizer)
        self._nook_tab.apply_settings(s, self._screen_width() - 68)
        self._update_closed_summary()
        self._snap_geometry(expanded=self._expanded, animate=False)
        self.update()

    # ------------------------------------------------------------------
    # Mouse, Hover, and Drag-to-Drop / Drag-to-Move
    # ------------------------------------------------------------------
    def enterEvent(self, event) -> None:  # noqa: N802
        self._hover_close_timer.stop()
        if self._store.settings.hover_to_open and not self._expanded:
            self._hover_open_timer.start(self._store.settings.hover_open_delay_ms)
        super().enterEvent(event)

    def leaveEvent(self, event) -> None:  # noqa: N802
        self._hover_open_timer.stop()
        if self._expanded and not self._locked and not self._editing_text and not self._dragging_out:
            self._hover_close_timer.start(220)
        super().leaveEvent(event)

    def _on_hover_open_fire(self) -> None:
        if self.underMouse():
            self.set_expanded(True)

    def _on_hover_close_fire(self) -> None:
        if not self.underMouse():
            self.set_expanded(False)

    def mousePressEvent(self, event) -> None:  # noqa: N802
        if event.button() == Qt.MouseButton.LeftButton:
            if not self._expanded:
                self._drag_offset = event.globalPosition().toPoint() - self.frameGeometry().topLeft()
                self.set_expanded(True)
            elif event.position().y() <= 34:
                # Allow moving the notch by its top header on Wayland if extension isn't enabled yet
                wh = self.windowHandle()
                if wh is not None and wh.startSystemMove():
                    event.accept()
                    return
        super().mousePressEvent(event)

    def mouseMoveEvent(self, event) -> None:  # noqa: N802
        if self._drag_offset is not None and (event.buttons() & Qt.MouseButton.LeftButton):
            new_pos = event.globalPosition().toPoint() - self._drag_offset
            self.move(new_pos.x(), self._target_rect(self._expanded).y())
            self._manual_x = new_pos.x() + self.width() // 2
        super().mouseMoveEvent(event)

    def mouseReleaseEvent(self, event) -> None:  # noqa: N802
        self._drag_offset = None
        super().mouseReleaseEvent(event)

    def dragEnterEvent(self, event) -> None:  # noqa: N802
        if self._dragging_out:
            event.ignore()
            return
        if event.possibleActions() & Qt.DropAction.CopyAction and any(u.isLocalFile() for u in event.mimeData().urls()):
            event.setDropAction(Qt.DropAction.CopyAction)
            event.accept()
            self.set_expanded(True)
            self.select_tab(1)

    def dropEvent(self, event) -> None:  # noqa: N802
        if self._dragging_out:
            event.ignore()
            return
        paths = [u.toLocalFile() for u in event.mimeData().urls() if u.isLocalFile()]
        if paths:
            self.set_expanded(True)
            self.select_tab(1)
            self._tray_tab.add_paths(paths)
            event.setDropAction(Qt.DropAction.CopyAction)
            event.accept()

    def _on_drag_out_changed(self, dragging: bool) -> None:
        self._dragging_out = dragging
        if dragging:
            self._hover_close_timer.stop()
        elif self._expanded and not self.underMouse() and not self._locked and not self._editing_text:
            self._hover_close_timer.start(250)

    def _on_left_wing_clicked(self) -> None:
        if self._media_state.active:
            self._mpris.play_pause()
        else:
            self.toggle_expanded()

    def _on_editing_changed(self, editing: bool) -> None:
        self._editing_text = editing

    # ------------------------------------------------------------------
    # Live Polling (Media, Downloads, Timer, Clock, Battery/Volume)
    # ------------------------------------------------------------------
    def _poll_media_and_downloads(self) -> None:
        state = self._mpris.poll()
        self._media_state = state
        self._nook_tab.update_media(state)
        self._viz.set_playing(state.playing)
        self._update_closed_summary()

        was_hidden = self._dl_pill.isHidden()
        if self._dl_monitor is not None:
            dl = self._dl_monitor.poll(rescan=self._dl_dirty)
            self._dl_dirty = False
            if dl.active and not self._compact_header:
                short = dl.filename if len(dl.filename) <= 18 else dl.filename[:17] + "…"
                self._dl_pill.setText(f"⬇ {short} · {dl.speed_mb_s:.1f} MB/s")
                self._dl_pill.setVisible(True)
            else:
                self._dl_pill.setVisible(False)
        else:
            self._dl_pill.setVisible(False)

        if was_hidden != self._dl_pill.isHidden() and self._expanded and self._active_tab == 0:
            self._snap_geometry(True)

    def _on_one_second_tick(self) -> None:
        self._sync_panel_color()
        self._nook_tab.update_clock()
        if self._timer_mgr.running:
            self._timer_mgr.tick()
            self._nook_tab.update_timer_display()

        if self._compact_header:
            return
        hud = self._hud_monitor.poll()
        battery = self._store.settings.show_battery_hud and hud.battery_percent is not None
        self._battery_icon.setVisible(battery)
        self._battery_text.setVisible(battery)
        if battery:
            charging = "⚡" if hud.battery_charging else ""
            self._battery_text.setText(f"{charging}{hud.battery_percent}%")
        volume = hud.volume_percent is not None
        self._volume_icon.setVisible(volume)
        self._volume_text.setVisible(volume)
        if volume:
            self._volume_icon.setPixmap(symbol_pixmap("muted" if hud.muted else "volume"))
            self._volume_text.setText(f"{hud.volume_percent}%")

    def _update_closed_summary(self) -> None:
        if self._media_state.playing:
            title = self._media_state.title
            prefix = "● " if self._media_state.is_live else ""
            available = self.CLOSED_W - 44 - self._left_badge.width() - self._viz.width() - 12
            self._closed_title.setText(self._closed_title.fontMetrics().elidedText(
                prefix + title, Qt.TextElideMode.ElideRight, available
            ))
            self._load_small_art(self._media_state.art_url)
            self._left_badge.setToolTip(f"{self._media_state.title} — click to Pause")
        elif self._timer_mgr.running:
            self._closed_title.setText(f"⏱ {self._timer_mgr.formatted}")
            self._clear_small_art("⏱")
        elif len(self._tray_mgr.items) > 0:
            n = len(self._tray_mgr.items)
            self._closed_title.setText(f"Tray · {n} file{'s' if n != 1 else ''}")
            self._clear_small_art(str(n))
        else:
            clock = self._store.settings.show_idle_clock
            self._closed_title.setText(datetime.datetime.now().strftime("%H:%M") if clock else "NotchHub")
            self._clear_small_art("●")

    def _clear_small_art(self, text: str) -> None:
        self._small_art_url = ""
        self._left_badge.setToolTip("Play / Pause" if self._media_state.active else "Open NotchHub")
        self._left_badge.setIcon(self._left_badge.icon().__class__())
        self._left_badge.setText(text)

    def _load_small_art(self, url: str) -> None:
        if not url:
            self._clear_small_art("♪")
            return
        if url == self._small_art_url and (self._art_retry_at is None or time.monotonic() < self._art_retry_at):
            return
        self._clear_small_art("♪")
        self._small_art_url = url
        self._art_retry_at = None
        if url.startswith("file://") or url.startswith("/"):
            local_path = QUrl(url).toLocalFile() if url.startswith("file://") else url
            pm = QPixmap(local_path)
            if not pm.isNull():
                self._apply_small_art(pm)
            else:
                self._art_retry_at = time.monotonic() + 8
            return
        if url.startswith(("http://", "https://")):
            request = QNetworkRequest(QUrl(url))
            request.setTransferTimeout(10000)
            reply = self._net.get(request)
            reply.finished.connect(lambda r=reply, u=url: self._on_small_art(r, u))

    def _on_small_art(self, reply: QNetworkReply, expected_url: str) -> None:
        try:
            if expected_url != self._small_art_url:
                return
            if reply.error() == QNetworkReply.NetworkError.NoError:
                pm = QPixmap()
                if pm.loadFromData(bytes(reply.readAll())):
                    self._apply_small_art(pm)
                    return
            self._art_retry_at = time.monotonic() + 8
        finally:
            reply.deleteLater()

    def _apply_small_art(self, pm: QPixmap) -> None:
        from PyQt6.QtGui import QIcon

        scaled = rounded_cover(pm, self._left_badge.width(), 6)
        self._left_badge.setText("")
        self._left_badge.setIcon(QIcon(scaled))
        self._left_badge.setIconSize(self._left_badge.size())

    def closeEvent(self, event) -> None:  # noqa: N802
        self._mirror_tab.stop_camera()
        super().closeEvent(event)
