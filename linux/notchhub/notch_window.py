"""Main interactive Notch window with concave-ear shape, animations, and tabs."""

from __future__ import annotations

import datetime
import os
import re
import subprocess
from pathlib import Path

from PyQt6.QtCore import (
    QEasingCurve,
    pyqtSignal,
    QFileSystemWatcher,
    QStandardPaths,
    QPoint,
    QPropertyAnimation,
    QProcess,
    QRect,
    Qt,
    QTimer,
)
from PyQt6.QtGui import QColor, QIcon, QPainter, QPainterPath, QPen, QPixmap
from PyQt6.QtWidgets import (
    QApplication,
    QGraphicsBlurEffect,
    QHBoxLayout,
    QLabel,
    QLayout,
    QPushButton,
    QStackedWidget,
    QVBoxLayout,
    QWidget,
)

from .vinyl import VinylWidget
from .localization import tr
from .appearance import music_accent, rounded_cover, set_symbol, symbol_pixmap
from .managers import FileTrayManager, NotesManager, TasksManager, TimerManager
from .mirror_tab import MirrorTabWidget
from .nook_tab import NookTabWidget
from .notifications import NotificationItem, NotificationMonitor
from .notifications_tab import NotificationsTabWidget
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


_RU_MONTHS = ("янв", "фев", "мар", "апр", "май", "июн", "июл", "авг", "сен", "окт", "ноя", "дек")
_EN_MONTHS = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")


def _system_clock_style(size_px: int | None = None) -> str:
    """Read GNOME interface font so the collapsed island matches the top bar."""
    fallback_size = size_px if size_px is not None else 16
    fallback = f"color: #f4f4f6; font-size: {fallback_size}px; font-weight: 600;"
    try:
        out = subprocess.check_output(
            ["gsettings", "get", "org.gnome.desktop.interface", "font-name"],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=1.5,
        ).strip().strip("'")
    except (OSError, subprocess.SubprocessError):
        return fallback
    m = re.match(r"^(.*?)\s+(\d+(?:\.\d+)?)$", out)
    if not m:
        return fallback
    raw_family, size_str = m.group(1).strip(), m.group(2)
    weight = 600
    weight_map = (
        ("Ultra-Bold", 800),
        ("Extra-Bold", 800),
        ("Semi-Bold", 600),
        ("Demi-Bold", 600),
        ("Ultra-Light", 200),
        ("Extra-Light", 200),
        ("Medium", 500),
        ("Bold", 700),
        ("Black", 900),
        ("Heavy", 900),
        ("Light", 300),
        ("Thin", 100),
        ("Regular", 400),
    )
    family = raw_family
    for token, css_w in weight_map:
        if re.search(rf"\b{re.escape(token)}\b", family, re.IGNORECASE):
            weight = css_w
            family = re.sub(rf"\b{re.escape(token)}\b", "", family, flags=re.IGNORECASE).strip()
            break
    family = re.sub(r"\s+", " ", family).strip() or "sans-serif"
    final_size = size_px if size_px is not None else max(12, min(18, int(round(float(size_str) * 1.35))))
    return f'color: #f4f4f6; font-family: "{family}"; font-size: {final_size}px; font-weight: {weight};'


class NotchWindow(QWidget):
    """Frameless top-center interactive notch panel."""

    settings_applied = pyqtSignal()
    CLOSED_W = 286
    CLOSED_H = 28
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
        self._dual_drop = False
        self._dragging_out = False
        self._active_tab = 0  # 0=Nook, 1=Tray, 2=Mirror, 3=Alerts
        self._drag_offset: QPoint | None = None
        self._manual_x: int | None = None
        self._media_state = MediaState()
        self._cover = QPixmap()
        self._cover_icon = QIcon()
        self._notif_peek_text = ""
        self._pause_grace = QTimer(self)
        self._track_peek = QTimer(self)
        self._notif_peek = QTimer(self)
        for timer in (self._pause_grace, self._track_peek, self._notif_peek):
            timer.setSingleShot(True)
            timer.timeout.connect(self._clear_notif_peek if timer is self._notif_peek else self._update_closed_summary)

        # Window flags: frameless, always-on-top.
        # On X11/XWayland, BypassWindowManagerHint lets the notch sit directly at y=0
        # inside the GNOME top bar instead of being clamped below the panel work area.
        self.setWindowTitle("NotchHub")
        flags = Qt.WindowType.FramelessWindowHint | Qt.WindowType.WindowStaysOnTopHint
        app = QApplication.instance()
        if app is not None and app.platformName() == "xcb":
            flags |= Qt.WindowType.BypassWindowManagerHint
        self.setWindowFlags(flags)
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
        self._download_label = ""
        self._hud_monitor = SystemHUDMonitor()
        self._notif_monitor = NotificationMonitor(parent=self)
        self._notif_monitor.notification_received.connect(self._on_notification_received)
        self._notif_monitor.notifications_changed.connect(self._refresh_alerts_badge)
        self._settings_dialog: SettingsDialog | None = None

        # Root layout
        self._root = QVBoxLayout(self)
        self._root.setSizeConstraint(QLayout.SizeConstraint.SetNoConstraint)
        self._root.setContentsMargins(22, 0, 22, 0)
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
        for idx, name in enumerate(("Nook", "Tray", "Mirror", "Alerts")):
            b = QPushButton(name)
            b.setFixedSize(62 if self._compact_header else 80, 30)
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
        self._nook_tab.cover_changed.connect(self._set_cover)
        self._nook_tab.editing_changed.connect(self._on_editing_changed)
        self._nook_tab.open_tray_requested.connect(lambda: self.select_tab(1))

        self._tray_tab = TrayTabWidget(self._tray_mgr)
        if diagnostics is not None:
            self._tray_tab.files_added.connect(lambda: diagnostics.event("tray_add"))
        self._tray_tab.files_changed.connect(self._update_closed_summary)
        self._tray_tab.drag_out_changed.connect(self._on_drag_out_changed)

        self._mirror_tab = MirrorTabWidget()
        self._alerts_tab = NotificationsTabWidget(self._notif_monitor)

        self._stack.addWidget(self._nook_tab)
        self._stack.addWidget(self._tray_tab)
        self._stack.addWidget(self._mirror_tab)
        self._stack.addWidget(self._alerts_tab)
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

        self._zones = [QLabel(self), QLabel(self)]
        for zone in self._zones:
            zone.setAlignment(Qt.AlignmentFlag.AlignCenter)
            zone.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
            zone.hide()
        self._hud = QLabel(self)
        self._hud.setStyleSheet("background: #242429; color: white; border-radius: 12px; font-size: 13px;")
        self._hud.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self._hud.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        self._hud.hide()
        self._hide_hud = QTimer(self)
        self._hide_hud.setSingleShot(True)
        self._hide_hud.timeout.connect(self._hud.hide)
        self._last_volume = self._last_brightness = None
        self._adjust = QProcess(self)
        self._adjust.finished.connect(self._adjusted)
        self._adjust.errorOccurred.connect(lambda _: self._show_hud("Adjustment unavailable"))
        self._wheel_delta = 0
        self._bound_screen = None
        app = QApplication.instance()
        if app is not None:
            app.primaryScreenChanged.connect(self._bind_screen)
            self._bind_screen(app.primaryScreen())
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
        self._small_glow = QLabel(bar)
        self._small_glow.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        self._small_glow.setFixedSize(26, 26)
        glow = QGraphicsBlurEffect(self._small_glow)
        glow.setBlurRadius(9)
        self._small_glow.setGraphicsEffect(glow)
        self._left_badge = QPushButton("●")
        self._left_badge.setFixedSize(26, 26)
        self._left_badge.setCursor(Qt.CursorShape.PointingHandCursor)
        self._left_badge.setToolTip("Click to toggle Play/Pause or open NotchHub")
        self._vinyl = VinylWidget(self._left_badge)
        self._vinyl.setFixedSize(31, 26)
        self._left_badge.setStyleSheet(
            "QPushButton { background: transparent; color: #8e8e93; border: none; border-radius: 6px; font-size: 10px; }"
            "QPushButton:hover { background: #2c2c34; }"
        )
        self._left_badge.clicked.connect(self._on_left_wing_clicked)

        self._closed_title = QLabel("NotchHub")
        self._closed_title.setTextFormat(Qt.TextFormat.PlainText)
        self._closed_title.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self._closed_title.setStyleSheet(_system_clock_style(self._store.settings.clock_font_size))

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
        ear = 10.0 if self._expanded else 8.0
        radius = 28.0 if self._expanded else min(12.0, max(4.0, h - ear))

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

        # Subtle light-gray outline along sides and bottom, strictly inset inside window bounds
        inset = 0.5
        border = QPainterPath()
        border.moveTo(0.0, inset)
        border.quadTo(ear + inset, inset, ear + inset, ear)
        border.lineTo(ear + inset, h - inset - radius)
        border.quadTo(ear + inset, h - inset, ear + inset + radius, h - inset)
        border.lineTo(w - ear - inset - radius, h - inset)
        border.quadTo(w - ear - inset, h - inset, w - ear - inset, h - inset - radius)
        border.lineTo(w - ear - inset, ear)
        border.quadTo(w - ear - inset, inset, w, inset)
        p.setBrush(Qt.BrushStyle.NoBrush)
        p.setPen(QPen(QColor(190, 190, 198, 115), 1.0))
        p.drawPath(border)

    # ------------------------------------------------------------------
    # Geometry & Expand / Collapse
    # ------------------------------------------------------------------
    def _bind_screen(self, screen) -> None:
        if self._bound_screen is screen:
            return
        if self._bound_screen is not None:
            for sig in (self._bound_screen.geometryChanged, self._bound_screen.availableGeometryChanged):
                try:
                    sig.disconnect(self._on_screen_changed)
                except TypeError:
                    pass
        self._bound_screen = screen
        if screen is not None:
            screen.geometryChanged.connect(self._on_screen_changed)
            screen.availableGeometryChanged.connect(self._on_screen_changed)

    def _on_screen_changed(self, _rect=None) -> None:
        self._compact_header = self._screen_width() < 546
        self._snap_geometry(expanded=self._expanded, animate=False)

    @staticmethod
    def _screen_width() -> int:
        screen = QApplication.primaryScreen()
        return screen.availableGeometry().width() if screen else 1920

    def _target_rect(self, expanded: bool) -> QRect:
        screen = QApplication.primaryScreen()
        geo = screen.geometry() if screen else QRect(0, 0, 1920, 1080)
        avail = screen.availableGeometry() if screen else geo
        settings = self._store.settings
        w = self.EXPANDED_W if expanded else self.CLOSED_W + settings.width_offset
        if expanded:
            if self._active_tab == 0 and self._dl_pill.isHidden():
                w = min(w, max(530, self._nook_tab.content_width() + 20 + 2 * settings.content_padding))
            w = min(w, avail.width() - 16)
        h = self.EXPANDED_H if expanded else self.CLOSED_H
        if self._manual_x is not None:
            center_x = self._manual_x
        else:
            center_x = geo.x() + geo.width() // 2
        x = max(avail.x() + 8, min(center_x - w // 2, avail.x() + avail.width() - w - 8))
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
        self._hud.hide()
        self._closed_bar.setVisible(not expanded)
        self._expanded_box.setVisible(expanded)
        padding = 6 + self._store.settings.content_padding
        v_pad = 6 if expanded else 0
        self._root.setContentsMargins(padding, v_pad, padding, v_pad)

        if expanded:
            if (
                self._store.settings.auto_open_tray_on_files
                and len(self._tray_mgr.items) > 0
                and not (self._store.settings.live_music and self._media_state.playing)
            ):
                self.select_tab(1)
        else:
            self._nook_tab._vol_popup.hide()
            self._nook_tab._go_today()

        self._snap_geometry(expanded=expanded, animate=True)
        self.update()

    def toggle_expanded(self) -> None:
        self.set_expanded(not self._expanded, force=True)

    def select_tab(self, index: int) -> None:
        if index == 0 and not self._store.settings.enable_nook:
            index = 1
        self._active_tab = index
        self._stack.setCurrentIndex(index)
        for i, btn in enumerate(self._tab_buttons):
            btn.setChecked(i == index)
        if index == 3:
            self._notif_monitor.mark_all_read()
        self._refresh_alerts_badge()
        if self._expanded:
            self._snap_geometry(True)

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
        if self._updater is None:
            return
        self.open_settings()
        self._settings_dialog.show_updates()

    def open_updates(self) -> None:
        if self._updater is None:
            return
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
            self._download_label = ""
            self._dl_pill.hide()
        self._tab_buttons[2].setText(tr("Mirror", s.language))
        self._tab_buttons[3].setVisible(s.enable_notifications)
        self._tray_tab.set_language(s.language)
        self._alerts_tab.set_language(s.language)
        if s.enable_notifications:
            self._notif_monitor.start()
        else:
            self._notif_monitor.stop()
            if self._active_tab == 3:
                self.select_tab(0)
        self._refresh_alerts_badge()
        self.settings_applied.emit()
        padding = 6 + s.content_padding
        v_pad = 6 if self._expanded else 0
        self._root.setContentsMargins(padding, v_pad, padding, v_pad)
        self._anim.setDuration(125 if s.snappy else 220)
        self._tab_buttons[0].setVisible(s.enable_nook)
        if not s.enable_nook and self._active_tab == 0:
            self.select_tab(1)
        self._refresh_cover_icon()
        self._closed_title.setStyleSheet(_system_clock_style(s.clock_font_size))
        self._viz.set_config(s.visualizer_style, s.colored_visualizer)
        self._nook_tab.apply_settings(s, self._screen_width() - 36 - 2 * s.content_padding)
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
        if QApplication.activePopupWidget() is not None or QApplication.activeModalWidget() is not None:
            return
        vol_popup = getattr(self._nook_tab, "_vol_popup", None)
        if vol_popup is not None and (vol_popup.isVisible() and (vol_popup.underMouse() or vol_popup.slider.isSliderDown())):
            return
        if not self.underMouse():
            self.set_expanded(False)

    def _show_hud(self, text):
        self._hud.setText(text)
        self._hud.setGeometry((self.width() - 208) // 2, 6, 208, 28)
        self._hud.show()
        self._hud.raise_()
        self._hide_hud.start(1500)

    def wheelEvent(self, event):
        if self._expanded and event.position().y() > 44:
            super().wheelEvent(event)
            return
        self._hover_open_timer.stop()
        event.accept()
        self._wheel_delta += event.angleDelta().y()
        steps = int(self._wheel_delta / 120)
        if not steps or self._adjust.state() != QProcess.ProcessState.NotRunning:
            return
        self._wheel_delta -= steps * 120
        s = self._store.settings
        self._adjusting_light = bool(event.modifiers() & Qt.KeyboardModifier.ShiftModifier)
        step = s.brightness_step if self._adjusting_light else s.volume_step
        if event.modifiers() & Qt.KeyboardModifier.ControlModifier:
            step /= 4
        cmd = self._hud_monitor.adjustment(self._adjusting_light, steps * step)
        if cmd:
            self._adjust.start(cmd[0], cmd[1:])
        else:
            self._show_hud("Need brightnessctl" if self._adjusting_light else "Need wpctl or pactl")

    def _adjusted(self, code, status):
        if code or status != QProcess.ExitStatus.NormalExit:
            self._show_hud("Adjustment unavailable")
            return
        s = self._store.settings
        if self._adjusting_light:
            self._last_brightness = self._hud_monitor.read_brightness()
            if s.brightness_hud and self._last_brightness is not None:
                self._show_hud(f"☀  {self._last_brightness}%")
        else:
            self._last_volume, muted = self._hud_monitor.read_volume()
            if s.show_volume_hud and self._last_volume is not None:
                self._show_hud("Muted" if muted else f"Volume  {self._last_volume}%")

    def mousePressEvent(self, event) -> None:  # noqa: N802
        if event.button() == Qt.MouseButton.LeftButton:
            if not self._expanded:
                self._drag_offset = None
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
            self._hover_open_timer.stop()
            if self._store.settings.dual_drop and not self._expanded:
                self._dual_drop = True
                self._hud.hide()
                self._closed_bar.hide()
                self._highlight_drop(event.position().x())
            else:
                self.set_expanded(True)
                self.select_tab(1)

    def _highlight_drop(self, x):
        half = self.width() // 2
        for index, zone in enumerate(self._zones):
            zone.setGeometry(12 + index * half, 5, half - 24, 28)
            zone.setText("Tray" if index else tr("Clipboard", self._store.settings.language))
            fill = "#266555" if index == int(x >= half) else "#303034"
            zone.setStyleSheet(f"background: {fill}; color: white; border-radius: 10px;")
            zone.show()

    def dragMoveEvent(self, event):
        if self._dual_drop:
            self._highlight_drop(event.position().x())
            event.setDropAction(Qt.DropAction.CopyAction)
            event.accept()
        else:
            super().dragMoveEvent(event)

    def dragLeaveEvent(self, event):
        self._end_drop()
        event.accept()

    def _end_drop(self):
        if self._dual_drop:
            self._dual_drop = False
            for zone in self._zones:
                zone.hide()
            self._closed_bar.setVisible(not self._expanded)

    def dropEvent(self, event) -> None:  # noqa: N802
        if self._dragging_out:
            event.ignore()
            return
        clipboard = self._dual_drop and event.position().x() < self.width() / 2
        self._end_drop()
        urls = [url for url in event.mimeData().urls() if url.isLocalFile()]
        if clipboard and urls:
            QApplication.clipboard().setMimeData(TrayTabWidget._build_file_mime(urls))
            event.setDropAction(Qt.DropAction.CopyAction)
            event.accept()
            return
        paths = [url.toLocalFile() for url in urls]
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
        if self._store.settings.live_music and self._media_state.active:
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
        if state.playing or not state.active:
            self._pause_grace.stop()
        elif self._media_state.playing:
            self._pause_grace.start(8000)
        if not state.playing:
            self._track_peek.stop()
        elif state.title and state.title != self._media_state.title:
            self._track_peek.start(2800)
        self._media_state = state
        self._vinyl.set_media(state)
        self._nook_tab.update_media(state)

        was_hidden = self._dl_pill.isHidden()
        if self._dl_monitor is not None:
            dl = self._dl_monitor.poll(rescan=self._dl_dirty)
            self._dl_dirty = False
            if dl.completed:
                self._show_hud(f"✓  {dl.completed} ↓")
            self._download_label = f"↓ {dl.count}  ·  {dl.speed_mb_s:.1f} MB/s" if dl.active else ""
            if dl.active and not self._compact_header:
                short = dl.filename if len(dl.filename) <= 18 else dl.filename[:17] + "…"
                self._dl_pill.setText(self._download_label if dl.count > 1 else f"⬇ {short} · {dl.speed_mb_s:.1f} MB/s")
                self._dl_pill.setVisible(True)
            else:
                self._dl_pill.setVisible(False)
        else:
            self._dl_pill.setVisible(False)

        self._update_closed_summary()
        if was_hidden != self._dl_pill.isHidden() and self._expanded and self._active_tab == 0:
            self._snap_geometry(True)

    def _on_one_second_tick(self) -> None:
        self._sync_panel_color()
        self._nook_tab.update_clock()
        if self._timer_mgr.items:
            self._timer_mgr.tick()
            self._nook_tab.update_timer_display()

        s = self._store.settings
        batt_pct, charging = self._hud_monitor.read_battery() if s.show_battery_hud else (None, False)
        vol_pct, muted = self._hud_monitor.read_volume() if s.show_volume_hud else (None, False)
        if s.brightness_hud and s.brightness_all:
            brightness = self._hud_monitor.read_brightness()
            if brightness is not None and self._last_brightness not in (None, brightness):
                self._show_hud(f"☀  {brightness}%")
            self._last_brightness = brightness
        if s.show_volume_hud and vol_pct is not None and self._last_volume not in (None, vol_pct):
            self._show_hud("Muted" if muted else f"Volume  {vol_pct}%")
        self._last_volume = vol_pct
        self._update_closed_summary()
        if self._compact_header:
            return
        battery = s.show_battery_hud and batt_pct is not None
        self._battery_icon.setVisible(battery)
        self._battery_text.setVisible(battery)
        if battery:
            charging_str = "⚡" if charging else ""
            self._battery_text.setText(f"{charging_str}{batt_pct}%")
        volume = s.show_volume_hud and vol_pct is not None
        self._volume_icon.setVisible(volume)
        self._volume_text.setVisible(volume)
        if volume:
            self._volume_icon.setPixmap(symbol_pixmap("muted" if muted else "volume"))
            self._volume_text.setText(f"{vol_pct}%")

    def _update_closed_summary(self) -> None:
        s = self._store.settings
        timer = self._timer_mgr.primary if s.live_timer else None
        music = (s.live_music and (self._media_state.playing or self._pause_grace.isActive())
                 and (not timer or self._track_peek.isActive()))
        vinyl = music and s.player_style == "vinyl"
        self._vinyl.accent = music_accent(self._media_state.source, s.accent_theme)
        self._viz.set_playing(music and self._media_state.playing, self._vinyl.accent)
        self._small_glow.setVisible(music and self._media_state.playing and s.ambient_glow
                                    and not self._cover.isNull())
        self._vinyl.setVisible(vinyl)
        self._left_badge.setFixedWidth(31 if vinyl else 26)
        self._left_badge.setIcon(QIcon())
        if music:
            title = self._media_state.title
            prefix = "● " if self._media_state.is_live else ""
            available = self.CLOSED_W + s.width_offset - 2 * s.content_padding - 24
            available -= self._left_badge.width() + self._viz.width()
            self._closed_title.setText(self._closed_title.fontMetrics().elidedText(
                prefix + title, Qt.TextElideMode.ElideRight, available
            ))
            if not vinyl:
                self._left_badge.setIcon(self._cover_icon)
                self._left_badge.setIconSize(self._left_badge.size())
            self._left_badge.setText("" if vinyl or not self._cover_icon.isNull() else "♪")
            action = "Pause" if self._media_state.playing else "Resume"
            details = " · ".join(filter(None, (title, self._media_state.artist, self._media_state.player_name)))
            self._closed_title.setToolTip(details if s.song_preview else "")
            self._left_badge.setToolTip(f"{details} — click to {action}" if s.song_preview else action)
        elif self._notif_peek.isActive() and self._notif_peek_text:
            available = self.CLOSED_W + s.width_offset - 2 * s.content_padding - 24
            available -= self._left_badge.width() + self._viz.width()
            self._closed_title.setText(self._closed_title.fontMetrics().elidedText(
                self._notif_peek_text, Qt.TextElideMode.ElideRight, available
            ))
            self._clear_small_art("●")
        elif timer:
            self._closed_title.setText(f"{'⏱' if timer.running else 'Ⅱ'} {timer.formatted}")
            self._clear_small_art("⏱")
        elif self._download_label:
            self._closed_title.setText(self._download_label)
            self._clear_small_art("↓")
        elif s.live_tray_badge and self._tray_mgr.items:
            n = len(self._tray_mgr.items)
            self._closed_title.setText(f"Tray · {n} file{'s' if n != 1 else ''}")
            self._clear_small_art(str(n))
        else:
            clock = self._store.settings.show_idle_clock
            self._closed_title.setText(self._format_idle_clock() if clock else "NotchHub")
            unread = self._notif_monitor.unread_count if s.enable_notifications else 0
            self._clear_small_art(str(unread) if unread else "●")

    def _format_idle_clock(self) -> str:
        now = datetime.datetime.now()
        if not self._store.settings.show_idle_date:
            return now.strftime("%H:%M")
        months = _RU_MONTHS if self._store.settings.language == "ru" else _EN_MONTHS
        month = months[now.month - 1]
        if self._store.settings.language == "ru":
            return f"{now.day} {month}  {now:%H:%M}"
        return f"{month} {now.day}  {now:%H:%M}"

    def _on_notification_received(self, item: NotificationItem) -> None:
        if self._expanded and self._active_tab == 3:
            self._notif_monitor.mark_all_read()
            return
        label = item.summary or item.app_name
        self._notif_peek_text = label
        self._notif_peek.start(4000)
        self._refresh_alerts_badge()
        self._update_closed_summary()

    def _clear_notif_peek(self) -> None:
        self._notif_peek_text = ""
        self._update_closed_summary()

    def _refresh_alerts_badge(self) -> None:
        s = self._store.settings
        base = tr("Alerts", s.language)
        unread = self._notif_monitor.unread_count if s.enable_notifications else 0
        self._tab_buttons[3].setText(f"{base} · {unread}" if unread else base)

    def _clear_small_art(self, text: str) -> None:
        self._closed_title.setToolTip("")
        active = self._store.settings.live_music and self._media_state.active
        self._left_badge.setToolTip("Play / Pause" if active else "Open NotchHub")
        self._left_badge.setText(text)

    def _set_cover(self, pm: QPixmap) -> None:
        self._vinyl.set_cover(pm)
        self._cover = pm
        self._refresh_cover_icon()
        self._update_closed_summary()

    def _refresh_cover_icon(self) -> None:
        if self._cover.isNull():
            self._cover_icon = QIcon()
            self._small_glow.clear()
            return
        radius = self._store.settings.artwork_corner_radius
        icon = rounded_cover(self._cover, 26, radius)
        self._cover_icon = QIcon(icon)
        self._small_glow.setPixmap(icon)

    def closeEvent(self, event) -> None:  # noqa: N802
        app = QApplication.instance()
        if app is not None:
            try:
                app.primaryScreenChanged.disconnect(self._bind_screen)
            except TypeError:
                pass
        if self._adjust.state() != QProcess.ProcessState.NotRunning:
            self._adjust.kill()
            self._adjust.waitForFinished(300)
        self._bind_screen(None)
        self._notif_monitor.stop()
        self._mirror_tab.stop_camera()
        self._nook_tab.close_resources()
        super().closeEvent(event)
