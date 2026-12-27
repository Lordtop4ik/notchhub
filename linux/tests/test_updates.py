import hashlib
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from notchhub.settings_store import SettingsStore

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
try:
    from PyQt6.QtCore import QProcess
    from PyQt6.QtWidgets import QApplication, QSystemTrayIcon
except ModuleNotFoundError:
    QApplication = None


@unittest.skipUnless(QApplication, "PyQt6 unavailable")
class UpdateTests(unittest.TestCase):
    def setUp(self):
        from notchhub.updater import Updater
        self.app = QApplication.instance() or QApplication([])
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        env = patch.dict(os.environ, XDG_CONFIG_HOME=self.tmp.name, XDG_DATA_HOME=self.tmp.name)
        env.start()
        self.addCleanup(env.stop)
        self.store = SettingsStore()
        self.store.settings.updates = False
        self.tray = QSystemTrayIcon()
        self.updater = Updater(self.store, self.tray, None)
        self.updater._process = Mock()
        self.updater._get = Mock()
        self.data = b"demo package"
        self.asset = {"name": "notchhub_9.0.0_all.deb", "state": "uploaded", "size": len(self.data),
                      "digest": "sha256:" + hashlib.sha256(self.data).hexdigest()}
        self.release = {"tag_name": "linux-v9.0.0", "assets": [self.asset]}

    def test_explicit_check_and_verified_install(self):
        updater = self.updater
        updater.check()
        updater._get.assert_not_called()
        updater.check(manual=True)
        updater._get.call_args.args[-1](None)
        self.assertEqual(self.store.settings.last_check, 0)
        updater.check(manual=True)
        updater._get.call_args.args[-1](json.dumps([self.release]).encode())
        self.assertEqual(updater.version, "9.0.0")
        self.assertFalse(self.store.settings.updates)
        updater._process.start.assert_not_called()
        updater.install_or_restart()
        updater._get.call_args.args[-1](b"X" * len(self.data))
        updater._process.start.assert_not_called()
        updater.install_or_restart()
        updater._get.call_args.args[-1](self.data)
        args = updater._process.start.call_args.args
        self.assertEqual(args[0], "/usr/bin/pkexec")
        path = Path(args[1][-1])
        self.assertEqual(path.read_bytes(), self.data)
        updater._finished(126, QProcess.ExitStatus.NormalExit)
        self.assertFalse(path.exists())
        self.assertFalse(updater.installed)
        updater.install_or_restart()
        updater._get.call_args.args[-1](self.data)
        updater._finished(0, QProcess.ExitStatus.NormalExit)
        self.assertTrue(updater.installed)

    def test_restart_preserves_xwayland(self):
        self.updater.package = ("9.0.0", self.asset["name"], self.asset["digest"], len(self.data))
        self.updater.installed = True
        with patch("notchhub.updater.QGuiApplication.platformName", return_value="xcb"), \
                patch("notchhub.updater.QProcess.startDetached", return_value=(True, 123)) as start, \
                patch("notchhub.updater.QCoreApplication.quit") as quit_app:
            self.updater.install_or_restart()
            start.assert_called_once_with("/usr/bin/notchhub", ["-platform", "xcb"])
            quit_app.assert_called_once()
        with patch("notchhub.updater.QGuiApplication.platformName", return_value="wayland"), \
                patch("notchhub.updater.QProcess.startDetached", return_value=(True, 124)) as start, \
                patch("notchhub.updater.QCoreApplication.quit") as quit_app:
            self.updater.install_or_restart()
            start.assert_called_once_with("/usr/bin/notchhub", [])
            quit_app.assert_called_once()

    def test_diagnostics_close_aborts_replies_and_clears_connection_cache(self):
        from notchhub.diagnostics import Diagnostics
        diag = Diagnostics.__new__(Diagnostics)
        diag.updater = self.updater
        updater_reply = Mock()
        analytics_reply = Mock()
        self.updater._replies.add(updater_reply)
        self.updater.automatic_reply = updater_reply
        diag.pending = {analytics_reply}
        diag.network = Mock()
        diag.close()
        updater_reply.abort.assert_called_once()
        analytics_reply.abort.assert_called_once()
        diag.network.clearConnectionCache.assert_called_once()
        self.assertFalse(self.updater._replies)
        self.assertIsNone(self.updater.automatic_reply)
        self.assertFalse(diag.pending)

    def test_target_rect_respects_panel_and_dock_without_double_offset(self):
        from PyQt6.QtCore import QRect
        from notchhub.notch_window import NotchWindow
        window = NotchWindow(self.store)
        self.addCleanup(window.close)
        window._media_timer.stop()
        window._clock_timer.stop()
        fake_screen = Mock()
        fake_screen.geometry.return_value = QRect(0, 0, 1470, 802)
        fake_screen.availableGeometry.return_value = QRect(66, 32, 1404, 770)
        with patch("notchhub.notch_window.QApplication.primaryScreen", return_value=fake_screen):
            self.store.settings.top_offset_px = 0
            closed = window._target_rect(False)
            expanded = window._target_rect(True)
            self.assertEqual((closed.x(), closed.y()), (592, 0))
            self.assertEqual(expanded.y(), 0)
            self.assertGreaterEqual(expanded.x(), 74)
            self.store.settings.top_offset_px = 32
            self.assertEqual(window._target_rect(False).y(), 32)
            self.store.settings.top_offset_px = 48
            self.assertEqual(window._target_rect(False).y(), 48)

    def test_mirror_defers_qtmultimedia_until_camera_start(self):
        from notchhub.mirror_tab import MirrorTabWidget
        with patch.dict(sys.modules, {"PyQt6.QtMultimedia": None}):
            widget = MirrorTabWidget()
            self.addCleanup(widget.close)
            self.assertEqual(widget._preview.text(), "Camera Off")
            widget.start_camera()
            self.assertIn("python3-pyqt6.qtmultimedia", widget._preview.text())

    def test_click_expand_keeps_center_and_modal_blocks_autoclose(self):
        from PyQt6.QtCore import QPoint, Qt
        from PyQt6.QtTest import QTest
        from notchhub.notch_window import NotchWindow
        window = NotchWindow(self.store)
        self.addCleanup(window.close)
        window._media_timer.stop()
        window._clock_timer.stop()
        window.show()
        QTest.mousePress(window, Qt.MouseButton.LeftButton, pos=QPoint(100, 18))
        QTest.mouseMove(window, QPoint(110, 18))
        QTest.mouseRelease(window, Qt.MouseButton.LeftButton, pos=QPoint(110, 18))
        self.assertTrue(window._expanded)
        self.assertIsNone(window._manual_x)
        with patch.object(window, "underMouse", return_value=False):
            with patch("notchhub.notch_window.QApplication.activeModalWidget", return_value=object()):
                window._on_hover_close_fire()
                self.assertTrue(window._expanded)
            with patch("notchhub.notch_window.QApplication.activePopupWidget", return_value=object()):
                window._on_hover_close_fire()
                self.assertTrue(window._expanded)
            window._on_hover_close_fire()
            self.assertFalse(window._expanded)

    def test_tray_resize_keeps_russian_and_screenshot_uses_portal_fallback(self):
        from notchhub.managers import FileTrayManager
        from notchhub.nook_tab import NookTabWidget
        from notchhub.tray_tab import TrayTabWidget
        tray = TrayTabWidget(FileTrayManager(Path(self.tmp.name) / "tray"))
        self.addCleanup(tray.close)
        tray.set_language("ru")
        tray.show()
        tray.resize(400, 160)
        self.app.processEvents()
        self.assertEqual(tray._add_btn.text(), "+ Файлы")
        tray.resize(620, 160)
        self.app.processEvents()
        self.assertEqual(tray._add_btn.text(), "+ Файлы")
        with patch("notchhub.nook_tab.shutil.which", side_effect=lambda cmd: "/usr/bin/gdbus" if cmd == "gdbus" else None), \
                patch("notchhub.nook_tab.subprocess.Popen") as popen:
            NookTabWidget._take_screenshot()
            popen.assert_called_once()
            self.assertEqual(popen.call_args.args[0][0], "gdbus")
            self.assertIn("org.freedesktop.portal.Screenshot.Screenshot", popen.call_args.args[0])

    def test_one_second_tick_skips_disabled_hud_and_updates_closed_timer(self):
        from notchhub.notch_window import NotchWindow
        window = NotchWindow(self.store)
        self.addCleanup(window.close)
        window._media_timer.stop()
        window._clock_timer.stop()
        self.store.settings.show_volume_hud = False
        self.store.settings.show_battery_hud = False
        window._timer_mgr.start(10)
        with patch.object(window._hud_monitor, "read_volume") as read_vol, \
                patch.object(window._hud_monitor, "read_battery") as read_batt:
            window._on_one_second_tick()
            read_vol.assert_not_called()
            read_batt.assert_not_called()
        self.assertIn("00:09", window._closed_title.text())

    def test_daily_download_waits_for_explicit_install(self):
        self.store.settings.updates = self.store.settings.auto_download = True
        updater = self.updater
        updater.check()
        updater._get.call_args.args[-1](json.dumps([self.release]).encode())
        updater._get.call_args.args[-1](self.data)
        self.assertFalse(updater.busy)
        updater._process.start.assert_not_called()
        updater.check()
        self.assertEqual(updater._get.call_count, 2)
        updater.install_or_restart()
        self.assertEqual(updater._get.call_count, 2)
        updater._process.start.assert_called_once()
        updater._finished(0, QProcess.ExitStatus.NormalExit)

    def test_language_preserves_player_values_and_note_styles(self):
        from notchhub.notch_window import NotchWindow
        from notchhub.managers import NotesManager
        window = NotchWindow(self.store)
        self.addCleanup(window.close)
        window.open_settings()
        dialog = window._settings_dialog
        dialog._player_style.setCurrentText("Vinyl")
        dialog._language.setCurrentIndex(1)
        self.assertEqual(dialog._player_style.currentText(), "Винил")
        self.assertEqual(SettingsStore().settings.player_style, "vinyl")
        nook = window._nook_tab
        nook._note_edit.setPlainText("Первый")
        nook._formats["bold"].click()
        nook._switch_note(0)
        nook._note_edit.setPlainText("Второй")
        nook._switch_note(1)
        self.assertEqual(nook._note_edit.toPlainText(), "Первый")
        self.assertTrue(NotesManager().notes[1].bold)
        dialog._activities["enable_nook"].click()
        self.assertEqual(window._active_tab, 1)
        self.assertTrue(window._tab_buttons[0].isHidden())
        dialog.close()

    def test_reject_unverified_or_mismatched_asset(self):
        from notchhub.updater import find_update
        for changes in ({"digest": None}, {"size": 0}, {"state": "pending"}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                find_update([{**self.release, "assets": [{**self.asset, **changes}]}])
        with self.assertRaises(ValueError):
            find_update([{**self.release, "tag_name": "linux-v8.0.0"}])

    def test_time_settings_are_independent_and_persistent(self):
        from notchhub.notch_window import NotchWindow
        window = NotchWindow(self.store)
        self.addCleanup(window.close)
        window._clock_timer.stop()
        window._media_timer.stop()
        window.open_settings()
        dialog = window._settings_dialog
        self.addCleanup(dialog.close)
        dialog._idle_clock.click()
        self.assertEqual(window._closed_title.text(), "NotchHub")
        self.assertFalse(window._nook_tab._scrubber.isHidden())
        dialog._track_progress.click()
        self.assertTrue(window._nook_tab._scrubber.isHidden())
        self.assertTrue(window._nook_tab._elapsed.isHidden())
        self.assertTrue(window._nook_tab._remaining.isHidden())
        self.assertFalse(window._nook_tab._play_btn.isHidden())
        saved = SettingsStore().settings
        self.assertFalse(saved.show_idle_clock or saved.show_track_progress)
        dialog._idle_clock.click()
        self.assertRegex(window._closed_title.text(), r"^[A-Za-zа-яА-Я0-9 ]+\d\d:\d\d$")
        dialog._idle_date.click()
        self.assertRegex(window._closed_title.text(), r"^\d\d:\d\d$")
        self.assertTrue(window._nook_tab._scrubber.isHidden())
