"""Application entrypoint with System Tray icon and single-instance lifecycle."""

from __future__ import annotations

import os
import signal
import sys
from pathlib import Path

from PyQt6.QtCore import Qt
from PyQt6.QtGui import QAction, QColor, QIcon, QPainter, QPixmap
from PyQt6.QtWidgets import QApplication, QMenu, QSystemTrayIcon

from . import __app_name__, __version__
from .notch_window import NotchWindow
from .diagnostics import Diagnostics
from .localization import tr
from .settings_store import SettingsStore
from .settings_dialog import welcome
from .session import qt_arguments


def _make_tray_icon() -> QIcon:
    # Prefer installed SVG icon if available
    svg = Path("/usr/share/icons/hicolor/scalable/apps/notchhub.svg")
    if svg.exists():
        icon = QIcon(str(svg))
        if not icon.isNull():
            return icon

    # Fallback programmatic monochrome pill icon
    pm = QPixmap(64, 64)
    pm.fill(Qt.GlobalColor.transparent)
    p = QPainter(pm)
    p.setRenderHint(QPainter.RenderHint.Antialiasing)
    p.setPen(Qt.PenStyle.NoPen)
    p.setBrush(QColor("#ffffff"))
    p.drawRoundedRect(6, 18, 52, 26, 13, 13)
    p.setBrush(QColor("#000000"))
    p.drawEllipse(18, 25, 12, 12)
    p.drawRoundedRect(35, 27, 14, 8, 4, 4)
    p.end()
    return QIcon(pm)


def main() -> int:
    # Allow Ctrl+C to cleanly terminate in terminal
    signal.signal(signal.SIGINT, signal.SIG_DFL)

    if "--debug" in sys.argv:
        os.environ["NOTCHHUB_DEBUG"] = "1"

    app = QApplication(qt_arguments(sys.argv, os.environ))
    if "--debug" in sys.argv:
        print(f"[NotchHub {__version__}] Qt platform: {app.platformName()}", flush=True)
    app.setApplicationName(__app_name__)
    app.setApplicationVersion(__version__)
    app.setQuitOnLastWindowClosed(False)

    store = SettingsStore()
    first = not store.settings.reviewed
    if first and not welcome(store.settings):
        return 0
    tray = QSystemTrayIcon(_make_tray_icon(), app)
    diagnostics = Diagnostics(store, tray)
    diagnostics.install()
    if first:
        store.settings.reviewed = True
        diagnostics.event("onboarding_completed")
    if store.settings.last_version and store.settings.last_version != __version__:
        diagnostics.event("updated")
    store.settings.last_version = __version__
    store.save()
    window = NotchWindow(store, diagnostics)
    window.show()

    # System tray menu (Ubuntu GNOME AppIndicator)
    tray.setToolTip(f"{__app_name__} {__version__}")

    menu = QMenu()
    toggle_act = QAction("Toggle Notch", menu)
    toggle_act.triggered.connect(window.toggle_expanded)
    menu.addAction(toggle_act)

    menu.addSeparator()
    nook_act = QAction("Open Nook", menu)
    nook_act.triggered.connect(lambda: (window.set_expanded(True), window.select_tab(0)))
    tray_act = QAction("Open File Tray", menu)
    tray_act.triggered.connect(lambda: (window.set_expanded(True), window.select_tab(1)))
    mirror_act = QAction("Open Mirror", menu)
    mirror_act.triggered.connect(lambda: (window.set_expanded(True), window.select_tab(2)))
    alerts_act = QAction("Open Alerts", menu)
    alerts_act.triggered.connect(lambda: (window.set_expanded(True), window.select_tab(3)))
    menu.addAction(nook_act)
    menu.addAction(tray_act)
    menu.addAction(mirror_act)
    menu.addAction(alerts_act)

    menu.addSeparator()
    lock_act = QAction("Lock Open", menu)
    lock_act.triggered.connect(window.toggle_lock)
    settings_act = QAction("Settings…", menu)
    settings_act.triggered.connect(window.open_settings)
    updates_act = QAction("Check for Updates…", menu)
    updates_act.triggered.connect(window.open_updates)
    quit_act = QAction("Quit NotchHub", menu)
    quit_act.triggered.connect(app.quit)
    diagnostics.updater.changed.connect(lambda: quit_act.setEnabled(not diagnostics.updater.installing))
    menu.addAction(lock_act)
    menu.addAction(settings_act)
    menu.addAction(updates_act)
    menu.addSeparator()
    menu.addAction(quit_act)

    actions = [(action, action.text()) for action in menu.actions() if not action.isSeparator()]

    def refresh_menu():
        for action, text in actions:
            action.setText(tr(text, store.settings.language))
        nook_act.setVisible(store.settings.enable_nook)

    refresh_menu()
    window.settings_applied.connect(refresh_menu)
    tray.setContextMenu(menu)
    tray.messageClicked.connect(lambda: window.show_updates() if diagnostics.updater.version else window.open_settings())
    tray.activated.connect(
        lambda reason: window.toggle_expanded()
        if reason == QSystemTrayIcon.ActivationReason.Trigger
        else None
    )
    def _shutdown() -> None:
        window.close()
        diagnostics.close()
        tray.hide()
        app.processEvents()

    app.aboutToQuit.connect(_shutdown)
    tray.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
