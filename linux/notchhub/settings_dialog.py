"""Settings dialog for NotchHub Linux."""

from __future__ import annotations

from PyQt6.QtCore import Qt, pyqtSignal
from PyQt6.QtGui import QColor, QPainter
from PyQt6.QtWidgets import (
    QCheckBox,
    QComboBox,
    QDialog,
    QDoubleSpinBox,
    QFormLayout,
    QHBoxLayout,
    QLabel,
    QPushButton,
    QScrollArea,
    QSlider,
    QSpinBox,
    QStyle,
    QStyleOptionButton,
    QTabWidget,
    QVBoxLayout,
    QWidget,
)

from . import __version__
from .appearance import ACCENTS
from .settings_store import SettingsStore
from .diagnostics import NOTICE
from .localization import tr


class _Switch(QCheckBox):
    """Keep checkbox keyboard and accessibility behavior with a theme-independent thumb."""

    def __init__(self, title):
        super().__init__(title)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setStyleSheet(
            "QCheckBox { spacing: 9px; }"
            "QCheckBox::indicator { width: 34px; height: 20px; border-radius: 10px; background: #595960; }"
            "QCheckBox::indicator:checked { background: #27ae92; }"
        )

    def paintEvent(self, event):  # noqa: N802
        super().paintEvent(event)
        option = QStyleOptionButton()
        self.initStyleOption(option)
        rect = self.style().subElementRect(QStyle.SubElement.SE_CheckBoxIndicator, option, self)
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.setPen(Qt.PenStyle.NoPen)
        painter.setBrush(QColor("white"))
        right = self.isChecked() != self.isRightToLeft()
        painter.drawEllipse(rect.x() + (16 if right else 2), rect.y() + 2, 16, 16)


def privacy_controls(form, settings):
    controls = {}
    for key, title in (("updates", "Check GitHub daily for updates"),
                       ("crashes", "Crash reports"), ("analytics", "Usage analytics")):
        box = _Switch(title)
        box.setChecked(getattr(settings, key))
        form.addRow(box)
        controls[key] = box
    notice = QLabel(NOTICE)
    notice.setWordWrap(True)
    notice.setMinimumHeight(notice.heightForWidth(350))
    form.addRow(notice)
    return controls


def welcome(settings):
    dialog = QDialog()
    dialog.setWindowTitle("Welcome to NotchHub")
    dialog.setFixedWidth(455)
    dialog.setStyleSheet(
        "QDialog {background: #141417;} QLabel, QCheckBox {color: #f2f2f7;}"
        "QComboBox {padding: 5px; background: #29292e; color: white; border-radius: 6px;}"
        "QPushButton {padding: 9px; background: #83e3cf; color: #102721; border-radius: 8px; font-weight: bold;}"
    )
    layout = QFormLayout(dialog)
    layout.setContentsMargins(24, 24, 24, 24)
    layout.setVerticalSpacing(14)
    language = QComboBox()
    language.addItems(["English", "Русский"])
    language.setCurrentIndex(int(settings.language == "ru"))
    layout.addRow(language)
    title = QLabel()
    title.setStyleSheet("font-size: 21px; font-weight: bold;")
    layout.addRow(title)
    message = QLabel()
    message.setWordWrap(True)
    layout.addRow(message)
    controls = privacy_controls(layout, settings)
    labels = [(w, w.text()) for w in dialog.findChildren((QLabel, QCheckBox)) if w.text()]
    done = QPushButton()
    done.clicked.connect(dialog.accept)
    layout.addRow(done)

    def translate():
        ru = language.currentIndex() == 1
        title.setText("Добро пожаловать в NotchHub" if ru else "Welcome to NotchHub")
        message.setText("Наведите курсор на вырез, чтобы открыть плеер. Перетащите файлы в Tray. "
                        "В настройках можно выбрать винил и добавить виджеты." if ru else
                        "Hover over the notch to open the player. Drop files into Tray. "
                        "Choose Vinyl and add widgets in Settings.")
        for widget, text in labels:
            widget.setText(tr(text, "ru" if ru else "en"))
        for label in (message, *(w for w, _ in labels if isinstance(w, QLabel))):
            label.setMinimumHeight(label.heightForWidth(396) + 6)
        done.setText("Начать" if ru else "Get started")
        dialog.adjustSize()

    language.currentIndexChanged.connect(translate)
    translate()
    if not dialog.exec():
        return False
    settings.language = "ru" if language.currentIndex() else "en"
    for key, control in controls.items():
        setattr(settings, key, control.isChecked())
    return True


class SettingsDialog(QDialog):
    """Tabbed Settings window matching NotchHub macOS categories."""

    settings_changed = pyqtSignal()

    def __init__(self, store: SettingsStore, parent: QWidget | None = None, updater=None) -> None:
        super().__init__(parent)
        self._store = store
        self._updater = updater
        self.setWindowTitle("NotchHub Settings")
        self.setMinimumSize(460, 300)
        self.resize(490, 530)
        self.setStyleSheet(
            "QDialog { background: #141417; color: #f2f2f7; }"
            "QTabWidget::pane { border: 1px solid #26262e; border-radius: 8px; padding: 8px; }"
            "QTabBar::tab { background: #1c1c21; color: #a1a1aa; padding: 6px 14px; border-top-left-radius: 6px; border-top-right-radius: 6px; }"
            "QTabBar::tab:selected { background: #2c2c34; color: #ffffff; }"
            "QCheckBox, QLabel { color: #f2f2f7; font-size: 12px; }"
            "QComboBox, QSpinBox, QDoubleSpinBox { background: #1e1e24; color: #ffffff; border: 1px solid #32323c; border-radius: 6px; padding: 4px 8px; }"
            "QPushButton { background: #25252d; color: #ffffff; border: none; border-radius: 7px; padding: 6px 14px; }"
            "QPushButton:hover { background: #363642; }"
            "QPushButton:disabled { color: #909097; }"
            "QSlider::groove:horizontal { height: 4px; background: #515155; border-radius: 2px; }"
            "QSlider::sub-page:horizontal { background: #72d9c2; border-radius: 2px; }"
            "QSlider::handle:horizontal { width: 14px; margin: -5px 0; background: white; border-radius: 7px; }"
        )

        root = QVBoxLayout(self)
        tabs = QTabWidget()

        # --- General tab ---
        gen = QWidget()
        gen_form = QFormLayout(gen)
        gen_form.setSpacing(10)

        self._language = QComboBox()
        self._language.addItems(["English", "Русский"])
        gen_form.addRow("Language", self._language)
        self._hover_cb = _Switch("Expand notch automatically on mouse hover")
        self._auto_tray_cb = _Switch("Open Tray tab automatically when files are stored")
        self._autostart_cb = _Switch("Launch NotchHub automatically at login")
        self._downloads_cb = _Switch("Show live Downloads speed banner")
        self._battery_cb = _Switch("Show battery in the expanded header")

        self._top_offset = QSpinBox()
        self._top_offset.setRange(0, 80)
        self._top_offset.setSuffix(" px")
        self._top_offset.setToolTip(
            "0 px overlays top edge; set ~32 px to sit cleanly right below the Ubuntu GNOME top bar."
        )

        gen_form.addRow(self._hover_cb)
        gen_form.addRow(self._auto_tray_cb)
        gen_form.addRow(self._autostart_cb)
        gen_form.addRow(self._downloads_cb)
        gen_form.addRow(self._battery_cb)
        gen_form.addRow("Top Offset (GNOME bar):", self._top_offset)
        self._numbers = {}
        for key, title, low, high, unit in (
            ("hover_open_delay_ms", "Hover delay", 0, 1000, " ms"),
            ("width_offset", "Notch width adjustment", -30, 40, " px"),
            ("content_padding", "Content padding", 8, 24, " px"),
            ("volume_step", "Volume step", 1, 100, "%"),
            ("brightness_step", "Brightness step", 1, 100, "%"),
        ):
            field = QDoubleSpinBox() if unit == "%" else QSpinBox()
            field.setRange(low, high)
            field.setSuffix(unit)
            self._numbers[key] = field
            gen_form.addRow(title, field)
        hint = QLabel("Scroll on the collapsed notch for volume. Hold Shift for brightness, Ctrl for fine steps.")
        hint.setWordWrap(True)
        gen_form.addRow(hint)
        self._activities = {}
        for key, label in (("dual_drop", "Two drop zones (Clipboard and Tray)"),
                           ("snappy", "Faster opening and closing"),
                           ("song_preview", "Show track details on hover"),
                           ("brightness_hud", "Show brightness changes"),
                           ("brightness_all", "Include external brightness changes"),
                           ("live_music", "Show music in collapsed notch"),
                           ("live_timer", "Show timer in collapsed notch"),
                           ("live_tray_badge", "Show Tray count in collapsed notch"),
                           ("show_volume_hud", "Show volume indicator")):
            self._activities[key] = _Switch(label)
            gen_form.addRow(self._activities[key])
        self._privacy = privacy_controls(gen_form, self._store.settings)
        general_scroll = QScrollArea()
        general_scroll.setWidgetResizable(True)
        general_scroll.setStyleSheet("QScrollArea, QWidget#general { background: transparent; border: none; }")
        gen.setObjectName("general")
        general_scroll.setWidget(gen)
        tabs.addTab(general_scroll, "General")

        # --- Live Activities / Appearance tab ---
        live = QWidget()
        live_form = QFormLayout(live)
        live_form.setSpacing(10)

        self._player_style = QComboBox()
        self._player_style.addItems(["Classic", "Vinyl"])
        self._radius = QSpinBox()
        self._radius.setRange(0, 10)
        self._radius.setSuffix(" px")
        self._accent = QComboBox()
        self._accent.addItems(list(ACCENTS))
        self._accent.setToolTip("Spotify uses green and YouTube uses red. Other players use this color.")
        self._viz_combo = QComboBox()
        self._viz_combo.addItems(["bars", "wave", "spectrograph", "circle"])
        self._glow = _Switch("Ambient artwork glow")
        self._idle_clock = _Switch("Show clock when the notch is idle")
        self._idle_date = _Switch("Show date with idle clock")
        self._clock_font_size = QSpinBox()
        self._clock_font_size.setRange(10, 22)
        self._clock_font_size.setSuffix(" px")
        self._notifications_cb = _Switch("Capture desktop notifications")
        self._track_progress = _Switch("Show playback slider and track times")
        self._viz_colored = _Switch("Colored visualizer effects")

        self._opacity_slider = QSlider(Qt.Orientation.Horizontal)
        self._opacity_slider.setRange(70, 100)
        self._opacity_lbl = QLabel("100%")
        self._opacity_slider.valueChanged.connect(lambda v: self._opacity_lbl.setText(f"{v}%"))
        op_row = QHBoxLayout()
        op_row.addWidget(self._opacity_slider, 1)
        op_row.addWidget(self._opacity_lbl)

        live_form.addRow("Player Style:", self._player_style)
        live_form.addRow("Cover Corner Radius:", self._radius)
        live_form.addRow("Accent Color:", self._accent)
        live_form.addRow("Visualizer Style:", self._viz_combo)
        live_form.addRow(self._viz_colored)
        live_form.addRow(self._glow)
        live_form.addRow(self._idle_clock)
        live_form.addRow(self._idle_date)
        live_form.addRow("Clock font size:", self._clock_font_size)
        live_form.addRow(self._notifications_cb)
        live_form.addRow(self._track_progress)
        live_form.addRow("Notch Opacity:", op_row)
        tabs.addTab(live, "Appearance")

        # --- Nook Widgets tab ---
        nook = QWidget()
        nook_lay = QVBoxLayout(nook)
        nook_lay.setSpacing(8)
        for key, title in (("enable_nook", "Enable Nook tab"), ("widget_mirror", "Mirror in Nook (uses camera)")):
            self._activities[key] = _Switch(title)
            nook_lay.addWidget(self._activities[key])
        self._w_music = _Switch("Music Player (MPRIS)")
        self._w_calendar = _Switch("Clock & Week Calendar")
        self._w_timer = _Switch("Countdown Timer")
        self._w_notes = _Switch("Quick Notes")
        self._w_tasks = _Switch("Quick Tasks")
        self._w_clipboard = _Switch("Clipboard History")
        self._w_actions = _Switch("Quick Actions")
        for cb in (
            self._w_music,
            self._w_calendar,
            self._w_timer,
            self._w_notes,
            self._w_tasks,
            self._w_clipboard,
            self._w_actions,
        ):
            nook_lay.addWidget(cb)
        nook_lay.addStretch(1)
        tabs.addTab(nook, "Nook")

        if updater is not None:
            updates = QWidget()
            layout = QVBoxLayout(updates)
            layout.setSpacing(12)
            layout.addWidget(QLabel(f"NotchHub for Linux   ·   {__version__}"))
            self._activities["auto_download"] = _Switch("Download verified updates in the background")
            layout.addWidget(self._activities["auto_download"])
            self._privacy["updates"].toggled.connect(self._activities["auto_download"].setEnabled)
            self._activities["auto_download"].setEnabled(store.settings.updates)
            self._update_status = QLabel()
            self._update_status.setWordWrap(True)
            layout.addWidget(self._update_status)
            self._check = QPushButton("Check for updates")
            self._check.clicked.connect(lambda: updater.check(manual=True))
            self._install = QPushButton()
            self._install.setStyleSheet(
                "QPushButton:enabled { color: #102721; background: #83e3cf; font-weight: 600; }"
            )
            self._install.clicked.connect(updater.install_or_restart)
            layout.addWidget(self._check)
            layout.addWidget(self._install)
            layout.addStretch()
            note = QLabel("Linux previews come from GitHub Releases. Installation requires "
                          "system authorization. Daily checks can be changed in General.")
            note.setWordWrap(True)
            layout.addWidget(note)
            self._updates_index = tabs.addTab(updates, "Updates")
            updater.changed.connect(self._refresh_updates)
            self._refresh_updates()

        root.addWidget(tabs, 1)

        # Bottom buttons
        btns = QHBoxLayout()
        reset_btn = QPushButton("Reset All")
        reset_btn.clicked.connect(self._reset)
        close_btn = QPushButton("Done")
        close_btn.setStyleSheet("QPushButton { background: #0a84ff; color: #ffffff; font-weight: 600; }")
        close_btn.clicked.connect(self.accept)
        btns.addWidget(reset_btn)
        btns.addStretch(1)
        btns.addWidget(close_btn)
        root.addLayout(btns)

        self._tabs = tabs
        self._tab_titles = [tabs.tabText(i) for i in range(tabs.count())]
        self._labels = [(w, w.text()) for w in self.findChildren((QLabel, QCheckBox, QPushButton))
                        if w.text() and w not in (getattr(self, "_update_status", None), self._opacity_lbl)]
        for combo in (self._player_style, self._accent, self._viz_combo):
            for i in range(combo.count()):
                combo.setItemData(i, combo.itemText(i))
        self._load_into_ui()
        self._connect_signals()

    def _translate(self, language):
        self.setWindowTitle(tr("NotchHub Settings", language))
        for widget, title in self._labels:
            widget.setText(tr(title, language))
        for i, title in enumerate(self._tab_titles):
            self._tabs.setTabText(i, tr(title, language))
        for combo in (self._player_style, self._accent, self._viz_combo):
            for i in range(combo.count()):
                combo.setItemText(i, tr(combo.itemData(i), language))
        if self._updater:
            self._refresh_updates()

    def show_updates(self):
        self._tabs.setCurrentIndex(self._updates_index)

    def _refresh_updates(self):
        updater = self._updater
        language = self._store.settings.language
        self._update_status.setText(tr(updater.message, language))
        self._check.setEnabled(not updater.busy and not updater.installed)
        self._install.setVisible(bool(updater.version))
        self._install.setEnabled(not updater.busy)
        self._install.setText(tr("Restart NotchHub", language) if updater.installed
                              else f"{tr('Install', language)} {updater.version}")

    def _load_into_ui(self) -> None:
        self._loading = True
        s = self._store.settings
        for key, box in (self._privacy | self._activities).items():
            box.setChecked(getattr(s, key))
        for key, field in self._numbers.items():
            field.setValue(getattr(s, key))
        self._language.setCurrentIndex(int(s.language == "ru"))
        self._translate(s.language)
        self._hover_cb.setChecked(s.hover_to_open)
        self._auto_tray_cb.setChecked(s.auto_open_tray_on_files)
        self._autostart_cb.setChecked(s.launch_at_login)
        self._downloads_cb.setChecked(s.show_downloads_banner)
        self._battery_cb.setChecked(s.show_battery_hud)
        self._top_offset.setValue(s.top_offset_px)
        self._player_style.setCurrentIndex(int(s.player_style == "vinyl"))
        self._radius.setValue(s.artwork_corner_radius)
        self._radius.setEnabled(s.player_style != "vinyl")
        self._accent.setCurrentIndex(max(0, self._accent.findData(s.accent_theme)))
        idx = self._viz_combo.findData(s.visualizer_style)
        self._viz_combo.setCurrentIndex(max(0, idx))
        self._glow.setChecked(s.ambient_glow)
        self._idle_clock.setChecked(s.show_idle_clock)
        self._idle_date.setChecked(s.show_idle_date)
        self._clock_font_size.setValue(s.clock_font_size)
        self._notifications_cb.setChecked(s.enable_notifications)
        self._track_progress.setChecked(s.show_track_progress)
        self._viz_colored.setChecked(s.colored_visualizer)
        self._opacity_slider.setValue(int(round(s.glass_opacity * 100)))

        self._w_music.setChecked(s.widget_music)
        self._w_calendar.setChecked(s.widget_calendar)
        self._w_timer.setChecked(s.widget_timer)
        self._w_notes.setChecked(s.widget_notes)
        self._w_tasks.setChecked(s.widget_tasks)
        self._w_clipboard.setChecked(s.widget_clipboard)
        self._w_actions.setChecked(s.widget_actions)
        self._loading = False

    def _connect_signals(self) -> None:
        for cb in (
            *self._privacy.values(),
            *self._activities.values(),
            self._hover_cb,
            self._auto_tray_cb,
            self._autostart_cb,
            self._downloads_cb,
            self._battery_cb,
            self._viz_colored,
            self._glow,
            self._idle_clock,
            self._idle_date,
            self._notifications_cb,
            self._track_progress,
            self._w_music,
            self._w_calendar,
            self._w_timer,
            self._w_notes,
            self._w_tasks,
            self._w_clipboard,
            self._w_actions,
        ):
            cb.stateChanged.connect(self._save_from_ui)
        for field in self._numbers.values():
            field.valueChanged.connect(self._save_from_ui)
        self._language.currentIndexChanged.connect(self._save_from_ui)
        self._top_offset.valueChanged.connect(self._save_from_ui)
        self._player_style.currentIndexChanged.connect(self._save_from_ui)
        self._radius.valueChanged.connect(self._save_from_ui)
        self._clock_font_size.valueChanged.connect(self._save_from_ui)
        self._accent.currentIndexChanged.connect(self._save_from_ui)
        self._viz_combo.currentIndexChanged.connect(self._save_from_ui)
        self._opacity_slider.valueChanged.connect(self._save_from_ui)

    def _save_from_ui(self) -> None:
        if self._loading:
            return
        s = self._store.settings
        for key, box in (self._privacy | self._activities).items():
            setattr(s, key, box.isChecked())
        for key, field in self._numbers.items():
            setattr(s, key, field.value())
        language = "ru" if self._language.currentIndex() else "en"
        if language != s.language:
            s.language = language
            self._translate(language)
        s.hover_to_open = self._hover_cb.isChecked()
        s.auto_open_tray_on_files = self._auto_tray_cb.isChecked()
        s.launch_at_login = self._autostart_cb.isChecked()
        s.show_downloads_banner = self._downloads_cb.isChecked()
        s.show_battery_hud = self._battery_cb.isChecked()
        s.top_offset_px = self._top_offset.value()
        s.player_style = self._player_style.currentData().lower()
        self._radius.setEnabled(s.player_style != "vinyl")
        s.artwork_corner_radius = self._radius.value()
        s.accent_theme = self._accent.currentData()
        s.visualizer_style = self._viz_combo.currentData()
        s.ambient_glow = self._glow.isChecked()
        s.show_idle_clock = self._idle_clock.isChecked()
        s.show_idle_date = self._idle_date.isChecked()
        s.clock_font_size = self._clock_font_size.value()
        s.enable_notifications = self._notifications_cb.isChecked()
        s.show_track_progress = self._track_progress.isChecked()
        s.colored_visualizer = self._viz_colored.isChecked()
        s.glass_opacity = self._opacity_slider.value() / 100.0

        s.widget_music = self._w_music.isChecked()
        s.widget_calendar = self._w_calendar.isChecked()
        s.widget_timer = self._w_timer.isChecked()
        s.widget_notes = self._w_notes.isChecked()
        s.widget_tasks = self._w_tasks.isChecked()
        s.widget_clipboard = self._w_clipboard.isChecked()
        s.widget_actions = self._w_actions.isChecked()

        self._store.save()
        self.settings_changed.emit()

    def _reset(self) -> None:
        self._store.reset()
        self._load_into_ui()
        self.settings_changed.emit()
