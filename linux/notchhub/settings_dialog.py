"""Settings dialog for NotchHub Linux."""

from __future__ import annotations

from PyQt6.QtCore import pyqtSignal
from PyQt6.QtWidgets import (
    QCheckBox,
    QComboBox,
    QDialog,
    QFormLayout,
    QHBoxLayout,
    QLabel,
    QPushButton,
    QSlider,
    QSpinBox,
    QTabWidget,
    QVBoxLayout,
    QWidget,
)
from PyQt6.QtCore import Qt

from .settings_store import SettingsStore
from .diagnostics import NOTICE


def privacy_controls(form, settings):
    controls = {}
    for key, title in (("updates", "Check GitHub daily for updates"),
                       ("crashes", "Crash reports"), ("analytics", "Usage analytics")):
        box = QCheckBox(title)
        box.setChecked(getattr(settings, key))
        form.addRow(box)
        controls[key] = box
    notice = QLabel(NOTICE)
    notice.setWordWrap(True)
    form.addRow(notice)
    return controls


def review_privacy(store):
    dialog = QDialog()
    dialog.setWindowTitle("Updates and privacy")
    dialog.setMinimumWidth(420)
    form = QFormLayout(dialog)
    controls = privacy_controls(form, store.settings)
    save = QPushButton("Save choices")
    save.clicked.connect(dialog.accept)
    disable = QPushButton("Disable all")
    disable.clicked.connect(dialog.reject)
    form.addRow(disable, save)
    accepted = dialog.exec() == QDialog.DialogCode.Accepted
    for key, box in controls.items():
        setattr(store.settings, key, accepted and box.isChecked())
    store.settings.reviewed = True
    store.save()


class SettingsDialog(QDialog):
    """Tabbed Settings window matching NotchHub macOS categories."""

    settings_changed = pyqtSignal()

    def __init__(self, store: SettingsStore, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self._store = store
        self.setWindowTitle("NotchHub Settings")
        self.setMinimumSize(460, 380)
        self.setStyleSheet(
            "QDialog { background: #141417; color: #f2f2f7; }"
            "QTabWidget::pane { border: 1px solid #26262e; border-radius: 8px; padding: 8px; }"
            "QTabBar::tab { background: #1c1c21; color: #a1a1aa; padding: 6px 14px; border-top-left-radius: 6px; border-top-right-radius: 6px; }"
            "QTabBar::tab:selected { background: #2c2c34; color: #ffffff; }"
            "QCheckBox, QLabel { color: #f2f2f7; font-size: 12px; }"
            "QComboBox, QSpinBox { background: #1e1e24; color: #ffffff; border: 1px solid #32323c; border-radius: 6px; padding: 4px 8px; }"
            "QPushButton { background: #25252d; color: #ffffff; border: none; border-radius: 7px; padding: 6px 14px; }"
            "QPushButton:hover { background: #363642; }"
        )

        root = QVBoxLayout(self)
        tabs = QTabWidget()

        # --- General tab ---
        gen = QWidget()
        gen_form = QFormLayout(gen)
        gen_form.setSpacing(10)

        self._hover_cb = QCheckBox("Expand notch automatically on mouse hover")
        self._auto_tray_cb = QCheckBox("Open Tray tab automatically when files are stored")
        self._autostart_cb = QCheckBox("Launch NotchHub automatically at login")
        self._downloads_cb = QCheckBox("Show live Downloads speed banner")
        self._battery_cb = QCheckBox("Show Battery status in closed notch")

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
        self._privacy = privacy_controls(gen_form, self._store.settings)
        tabs.addTab(gen, "General")

        # --- Live Activities / Appearance tab ---
        live = QWidget()
        live_form = QFormLayout(live)
        live_form.setSpacing(10)

        self._viz_combo = QComboBox()
        self._viz_combo.addItems(["bars", "wave", "spectrograph", "circle"])
        self._glow = QCheckBox("Ambient artwork glow")
        self._viz_colored = QCheckBox("Colored visualizer effects")

        self._opacity_slider = QSlider(Qt.Orientation.Horizontal)
        self._opacity_slider.setRange(70, 100)
        self._opacity_lbl = QLabel("100%")
        self._opacity_slider.valueChanged.connect(lambda v: self._opacity_lbl.setText(f"{v}%"))
        op_row = QHBoxLayout()
        op_row.addWidget(self._opacity_slider, 1)
        op_row.addWidget(self._opacity_lbl)

        live_form.addRow("Visualizer Style:", self._viz_combo)
        live_form.addRow(self._viz_colored)
        live_form.addRow(self._glow)
        live_form.addRow("Notch Opacity:", op_row)
        tabs.addTab(live, "Appearance")

        # --- Nook Widgets tab ---
        nook = QWidget()
        nook_lay = QVBoxLayout(nook)
        nook_lay.setSpacing(8)
        self._w_music = QCheckBox("Music Player (MPRIS)")
        self._w_calendar = QCheckBox("Clock & Week Calendar")
        self._w_timer = QCheckBox("Countdown Timer")
        self._w_notes = QCheckBox("Quick Notes")
        self._w_tasks = QCheckBox("Quick Tasks")
        self._w_clipboard = QCheckBox("Clipboard History")
        self._w_actions = QCheckBox("Quick Actions")
        for cb in (
            *self._privacy.values(),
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

        self._load_into_ui()
        self._connect_signals()

    def _load_into_ui(self) -> None:
        self._loading = True
        s = self._store.settings
        for key, box in self._privacy.items():
            box.setChecked(getattr(s, key))
        self._hover_cb.setChecked(s.hover_to_open)
        self._auto_tray_cb.setChecked(s.auto_open_tray_on_files)
        self._autostart_cb.setChecked(s.launch_at_login)
        self._downloads_cb.setChecked(s.show_downloads_banner)
        self._battery_cb.setChecked(s.show_battery_hud)
        self._top_offset.setValue(s.top_offset_px)
        idx = self._viz_combo.findText(s.visualizer_style)
        self._viz_combo.setCurrentIndex(max(0, idx))
        self._glow.setChecked(s.ambient_glow)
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
            self._hover_cb,
            self._auto_tray_cb,
            self._autostart_cb,
            self._downloads_cb,
            self._battery_cb,
            self._viz_colored,
            self._glow,
            self._w_music,
            self._w_calendar,
            self._w_timer,
            self._w_notes,
            self._w_tasks,
            self._w_clipboard,
            self._w_actions,
        ):
            cb.stateChanged.connect(self._save_from_ui)
        self._top_offset.valueChanged.connect(self._save_from_ui)
        self._viz_combo.currentTextChanged.connect(self._save_from_ui)
        self._opacity_slider.valueChanged.connect(self._save_from_ui)

    def _save_from_ui(self) -> None:
        if self._loading:
            return
        s = self._store.settings
        for key, box in self._privacy.items():
            setattr(s, key, box.isChecked())
        s.hover_to_open = self._hover_cb.isChecked()
        s.auto_open_tray_on_files = self._auto_tray_cb.isChecked()
        s.launch_at_login = self._autostart_cb.isChecked()
        s.show_downloads_banner = self._downloads_cb.isChecked()
        s.show_battery_hud = self._battery_cb.isChecked()
        s.top_offset_px = self._top_offset.value()
        s.visualizer_style = self._viz_combo.currentText()
        s.ambient_glow = self._glow.isChecked()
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
