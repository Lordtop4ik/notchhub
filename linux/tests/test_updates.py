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
        self.assertRegex(window._closed_title.text(), r"^\d\d:\d\d$")
        self.assertTrue(window._nook_tab._scrubber.isHidden())
