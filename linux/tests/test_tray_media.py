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
