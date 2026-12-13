import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from notchhub.managers import FileTrayManager
from notchhub.system_linux import MprisController


class TrayMediaTests(unittest.TestCase):
    def test_order_and_managed_copies(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            files = [root / name for name in ("A", "B", "C")]
            for path in files:
                path.write_text(path.name)
            manager = FileTrayManager(root / "data")
            manager.add_paths(files)
            self.assertEqual([i.name for i in manager.items], ["A", "B", "C"])
            manager.add_paths(files[:1])
            reopened = FileTrayManager(root / "data")
            self.assertEqual([i.name for i in reopened.items], ["B", "C", "A"])
            self.assertFalse(reopened.add_paths([root]))
            reopened.clear_all()
            self.assertTrue(all(path.exists() for path in files))

    def test_spotify_gdbus(self):
        controller = MprisController()
        controller._has_gdbus = True
        bus = "org.mpris.MediaPlayer2.spotify"
        sample = """({'PlaybackStatus': <'Playing'>, 'Metadata': <{'xesam:title': <"Don't Stop">,
        'xesam:artist': <["O'Neill", 'Guest']>, 'xesam:album': <'Live'>,
        'mpris:artUrl': <'https://i.scdn.co/image/test'>, 'mpris:length': <int64 200000000>}>,
        'Position': <int64 50000000>},)"""
        with patch("subprocess.check_output", return_value=sample):
            state = controller._read_player_gdbus(bus)
        self.assertEqual((state.title, state.artist, state.album), ("Don't Stop", "O'Neill, Guest", "Live"))
        self.assertEqual(state.progress, 0.25)
        self.assertEqual(state.art_url, "https://i.scdn.co/image/test")
        self.assertTrue(state.playing)
        self.assertFalse(controller._build_state(bus, "", "Stopped", {"xesam:title": "Old"}, 0).active)

    def test_qt_keyboard_and_scroll(self):
        os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
        try:
            from PyQt6.QtWidgets import QApplication
        except ModuleNotFoundError:
            self.skipTest("PyQt6 unavailable")
        from PyQt6.QtTest import QTest
        from PyQt6.QtCore import Qt
        from notchhub.tray_tab import TrayTabWidget

        app = QApplication.instance() or QApplication([])
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            tray = TrayTabWidget(FileTrayManager(root / "data"))
            tray.resize(560, 180)
            tray.show()
            files = [root / f"Long file name {i}.txt" for i in range(12)]
            for path in files:
                path.touch()
            tray.add_paths([str(p) for p in files])
            bar = tray._scroll.horizontalScrollBar()
            for _ in range(100):
                if bar.maximum() > 0 and bar.value() == bar.maximum():
                    break
                QTest.qWait(10)
            self.assertGreater(bar.maximum(), 0)
            self.assertEqual(bar.value(), bar.maximum())
            QTest.keyClick(tray, Qt.Key.Key_Right)
            self.assertEqual(bar.value(), 0)
            QTest.keyClick(tray, Qt.Key.Key_Right, Qt.KeyboardModifier.ShiftModifier)
            self.assertEqual(len(tray._selected), 2)
            QTest.keyClick(tray, Qt.Key.Key_Left, Qt.KeyboardModifier.ShiftModifier)
            self.assertEqual(len(tray._selected), 1)
            QTest.keyClick(tray, Qt.Key.Key_Escape)
            self.assertFalse(tray._selected)
            tiles = list(tray._tiles.values())
            QTest.mouseClick(tiles[0], Qt.MouseButton.LeftButton)
            QTest.mouseClick(tiles[2], Qt.MouseButton.LeftButton, Qt.KeyboardModifier.ShiftModifier)
            self.assertEqual(len(tray._selected), 3)
            tray.hide()
            Path(tiles[1].item.path).unlink()
            tray.show()
            self.assertEqual(len(tray._tiles), 11)
            self.assertEqual(len(tray._selected), 2)
            tray.close()
            app.processEvents()

    def test_player_styles_colors_and_pause(self):
        os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
        try:
            from PyQt6.QtWidgets import QApplication
            from PyQt6.QtGui import QPixmap
        except ModuleNotFoundError:
            self.skipTest("PyQt6 unavailable")
        from notchhub.notch_window import NotchWindow
        from notchhub.settings_dialog import SettingsDialog
        from notchhub.settings_store import SettingsStore
        from notchhub.system_linux import MediaState

        app = QApplication.instance() or QApplication([])
        with tempfile.TemporaryDirectory() as tmp, patch.dict(
            os.environ, XDG_DATA_HOME=tmp, XDG_CONFIG_HOME=tmp, XDG_RUNTIME_DIR=tmp
        ):
            store = SettingsStore()
            window = NotchWindow(store)
            window.show()
            self.addCleanup(lambda: (window.close(), app.processEvents()))
            window._media_timer.stop()
            window._clock_timer.stop()
            dialog = SettingsDialog(store, window)
            dialog.settings_changed.connect(window.apply_settings)
            dialog._player_style.setCurrentText("Vinyl")
            dialog._accent.setCurrentText("Pink")
            self.assertEqual(SettingsStore().settings.player_style, "vinyl")
            state = MediaState(active=True, playing=True, title="First")
            with patch.object(window._mpris, "poll", side_effect=lambda: state):
                for source, channel in (("youtube", 0), ("spotify", 1), ("", 0)):
                    state.source = source
                    window._poll_media_and_downloads()
                    for style in ("spectrograph", "wave", "bars", "circle"):
                        dialog._viz_combo.setCurrentText(style)
                        image = window._viz.grab().toImage()
                        pixels = [image.pixelColor(x, y).getRgb()[:3]
                                  for x in range(image.width()) for y in range(image.height())]
                        bright = [rgb for rgb in pixels if max(rgb) > 90]
                        self.assertTrue(bright, style)
                        self.assertTrue(all(rgb[channel] == max(rgb) for rgb in bright), style)
                self.assertEqual(window._viz._accent.name(), "#ff375f")
                self.assertTrue(window._vinyl._timer.isActive())
                self.assertFalse(window._nook_tab._vinyl._timer.isActive())
                window._vinyl.skip(-1)
                state.title = "Second"
                window._poll_media_and_downloads()
                self.assertEqual(window._vinyl._direction, -1)
                start = window._vinyl._started
                self.assertIsNotNone(start)
                state.title = "Third"
                window._poll_media_and_downloads()
                self.assertEqual(window._vinyl._incoming, 1)
                cover = QPixmap(32, 32)
                cover.fill()
                window._nook_tab._set_art_pixmap(cover)
                self.assertEqual(window._vinyl._started, start)
                window.set_expanded(True)
                window._snap_geometry(True, animate=False)
                app.processEvents()
                self.assertFalse(window._vinyl._timer.isActive())
                self.assertTrue(window._nook_tab._vinyl._timer.isActive())
                self.assertFalse(window._nook_tab._vinyl._cover.isNull())
                state = MediaState(active=True, title="Third")
                window._poll_media_and_downloads()
                self.assertTrue(window._pause_grace.isActive())
                self.assertFalse(window._nook_tab._vinyl._timer.isActive())
                dialog._player_style.setCurrentText("Classic")
                self.assertTrue(window._nook_tab._art_label.isVisible())
                self.assertFalse(window._left_badge.icon().isNull())
                dialog._reset()
                self.assertEqual(store.settings.player_style, "classic")
                self.assertEqual(store.settings.accent_theme, "Blue")

    def test_notch_theme_and_widget_layout(self):
        os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
        try:
            from PyQt6.QtWidgets import QApplication
        except ModuleNotFoundError:
            self.skipTest("PyQt6 unavailable")
        from notchhub.notch_window import NotchWindow
        from notchhub.settings_store import SettingsStore
        from notchhub.system_linux import MediaState

        app = QApplication.instance() or QApplication([])
        with tempfile.TemporaryDirectory() as tmp, patch.dict(
            os.environ, XDG_DATA_HOME=tmp, XDG_CONFIG_HOME=tmp, XDG_RUNTIME_DIR=tmp
        ):
            panel = Path(tmp) / "notchhub-panel-color"
            panel.write_text("192334")
            store = SettingsStore()
            window = NotchWindow(store)
            window._media_timer.stop()
            window._clock_timer.stop()
            window.show()
            try:
                self.assertEqual(window.grab().toImage().pixelColor(45, 2).name(), "#192334")
                panel.unlink()
                window._sync_panel_color()
                self.assertEqual(window.grab().toImage().pixelColor(45, 2).name(), "#131313")
                window.set_expanded(True)
                window._snap_geometry(True, animate=False)
                app.processEvents()
                width = window.width()
                store.settings.widget_tasks = True
                store.settings.widget_calendar = True
                window.apply_settings()
                nook = window._nook_tab
                nook.update_media(MediaState(active=True, title="Ш" * 100, length_us=125000000,
                                             position_us=65000000))
                app.processEvents()
                limit = app.primaryScreen().geometry().width() - 16
                if width < limit:
                    self.assertGreater(window.width(), width)
                self.assertLessEqual(window.width(), limit)
                overflow = nook.content_width() > nook._scroll.viewport().width()
                self.assertEqual(nook._scroll.horizontalScrollBar().maximum() > 0, overflow)
                for left, right in zip(window._tab_buttons, window._tab_buttons[1:]):
                    self.assertFalse(left.geometry().intersects(right.geometry()))
                self.assertIn("…", nook._track_title.text())
                self.assertEqual(nook._elapsed.text(), "1:05")
                nook.update_media(MediaState(active=True, is_live=True))
                self.assertFalse(nook._scrubber.isEnabled())
                self.assertEqual(nook._elapsed.text(), "")
            finally:
                window.close()
                app.processEvents()

    def test_seek_mpris_track_and_relative_fallback(self):
        controller = MprisController()
        controller._bus = None
        controller._has_gdbus = True
        sample = """({'PlaybackStatus': <'Playing'>, 'CanSeek': <true>, 'Metadata': <{
            'mpris:trackid': <objectpath '/track/42'>, 'mpris:length': <int64 200000000>}>,
            'Position': <int64 50000000>},)"""
        with patch("subprocess.check_output", return_value=sample):
            state = controller._read_player_gdbus("org.mpris.MediaPlayer2.zen")
        controller._last_state = state
        with patch("subprocess.Popen") as send:
            controller.seek_fraction(0.75)
            self.assertEqual(send.call_args.args[0][-4:], [
                "org.mpris.MediaPlayer2.Player.SetPosition", "--", "/track/42", "150000000"
            ])
            state.track_id = ""
            controller.seek_fraction(0.1)
            self.assertEqual(send.call_args.args[0][-3:], [
                "org.mpris.MediaPlayer2.Player.Seek", "--", "-30000000"
            ])
            state.can_seek = False
            controller.seek_fraction(0.5)
            self.assertEqual(send.call_count, 2)
            controller.raise_player()
            self.assertEqual(send.call_args.args[0][-1], "org.mpris.MediaPlayer2.Raise")

    def test_seek_click_drag_keyboard_and_track_change(self):
        os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
        try:
            from PyQt6.QtWidgets import QApplication
        except ModuleNotFoundError:
            self.skipTest("PyQt6 unavailable")
        from PyQt6.QtCore import QPoint, Qt
        from PyQt6.QtTest import QTest
        from notchhub.notch_window import NotchWindow
        from notchhub.settings_store import SettingsStore
        from notchhub.system_linux import MediaState

        app = QApplication.instance() or QApplication([])
        with tempfile.TemporaryDirectory() as tmp, patch.dict(
            os.environ, XDG_DATA_HOME=tmp, XDG_CONFIG_HOME=tmp
        ):
            window = NotchWindow(SettingsStore())
            window._media_timer.stop()
            window._clock_timer.stop()
            window.show()
            try:
                window.set_expanded(True)
                window._snap_geometry(True, animate=False)
                app.processEvents()
                nook = window._nook_tab
                slider = nook._scrubber
                state = MediaState(active=True, title="Track", length_us=200000000)
                nook.update_media(state)
                mid = QPoint(slider.width() // 2, 10)
                end = QPoint(slider.width() - 1, 10)
                left = Qt.MouseButton.LeftButton
                with patch.object(window._mpris, "seek_fraction") as seek:
                    QTest.mouseClick(slider, left, pos=mid)
                    seek.assert_called_once_with(0.5)
                    QTest.mousePress(slider, left, pos=mid)
                    QTest.mouseMove(slider, end)
                    nook.update_media(state)
                    self.assertEqual(nook._elapsed.text(), "3:20")
                    self.assertEqual(seek.call_count, 1)
                    QTest.mouseRelease(slider, left, pos=end)
                    seek.assert_called_with(1.0)
                    QTest.keyClick(slider, Qt.Key.Key_Left)
                    self.assertEqual(seek.call_count, 3)
                    QTest.mousePress(slider, left, pos=mid)
                    nook.update_media(MediaState(active=True, title="Next", length_us=150000000))
                    QTest.mouseRelease(slider, left, pos=end)
                    self.assertEqual(seek.call_count, 3)
            finally:
                window.close()
                app.processEvents()
