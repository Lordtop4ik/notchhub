"""Unit tests for NotchHub Linux core logic and .deb package integrity."""

from __future__ import annotations

import hashlib
import io
import tarfile
import tempfile
import unittest
from pathlib import Path
import sys

LINUX_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(LINUX_DIR))

from notchhub.managers import FileTrayManager, NotesManager, TasksManager, TimerManager
from notchhub.settings_store import SettingsStore
from notchhub.system_linux import (
    DownloadMonitor,
    MprisController,
    SystemHUDMonitor,
    _parse_gdbus_metadata,
    friendly_player_name,
)
from build_deb import build_deb


class TestManagers(unittest.TestCase):
    def test_settings_roundtrip_and_reset(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            store = SettingsStore(Path(tmp))
            store.settings.top_offset_px = 32
            store.settings.visualizer_style = "wave"
            self.assertFalse(store.settings.ambient_glow)
            self.assertEqual(store.settings.glass_opacity, 1.0)
            store.settings.widget_notes = True
            store.settings.glass_opacity = 0.8
            store.settings.ambient_glow = True
            store.save()

            reloaded = SettingsStore(Path(tmp))
            self.assertEqual(reloaded.settings.top_offset_px, 32)
            self.assertEqual(reloaded.settings.visualizer_style, "wave")
            self.assertTrue(reloaded.settings.ambient_glow)
            self.assertEqual(reloaded.settings.glass_opacity, 0.8)
            self.assertTrue(reloaded.settings.widget_notes)

            reloaded.reset()
            self.assertEqual(reloaded.settings.top_offset_px, 0)
            self.assertFalse(reloaded.settings.ambient_glow)
            self.assertEqual(reloaded.settings.glass_opacity, 1.0)
            self.assertFalse(reloaded.settings.show_downloads_banner)
            enabled = [k for k, v in reloaded.settings.to_dict().items() if k.startswith("widget_") and v]
            self.assertEqual(enabled, ["widget_music"])

    def test_notes_and_tasks_persistence(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            notes = NotesManager(Path(tmp))
            n = notes.add_note("#5ac8fa")
            notes.update_note(n.id, "Hello Ubuntu 26.04")
            reloaded_notes = NotesManager(Path(tmp))
            self.assertEqual(reloaded_notes.notes[0].text, "Hello Ubuntu 26.04")
            self.assertEqual(reloaded_notes.notes[0].color, "#5ac8fa")

            tasks = TasksManager(Path(tmp))
            t = tasks.add_task("Send .deb to friend")
            assert t is not None
            tasks.toggle_task(t.id)
            reloaded_tasks = TasksManager(Path(tmp))
            self.assertEqual(len(reloaded_tasks.tasks), 1)
            self.assertTrue(reloaded_tasks.tasks[0].done)

    def test_timer_countdown_and_callback(self) -> None:
        fired = []
        tm = TimerManager(on_finished=lambda: fired.append(True))
        tm.start(3601)
        paused = tm.primary
        paused.running = False
        tm.start(10)
        self.assertEqual(tm.primary.formatted, "00:10")
        for _ in range(9):
            self.assertFalse(tm.tick())
        self.assertTrue(tm.tick())
        self.assertEqual(fired, [True])
        self.assertIs(tm.primary, paused)
        self.assertEqual(paused.formatted, "01:00:01")
        paused.running = True
        tm.tick()
        self.assertEqual(paused.formatted, "01:00:00")

    def test_file_tray_copy_and_remove(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = root / "sample.txt"
            src.write_text("notchhub payload", encoding="utf-8")

            mgr = FileTrayManager(root / "data")
            added = mgr.add_paths([src])
            self.assertEqual(len(added), 1)
            self.assertTrue(Path(added[0].path).exists())

            # Reload from disk
            mgr2 = FileTrayManager(root / "data")
            self.assertEqual(len(mgr2.items), 1)
            self.assertEqual(mgr2.items[0].name, "sample.txt")

            mgr2.remove_ids({mgr2.items[0].id})
            self.assertEqual(len(mgr2.items), 0)
            self.assertFalse(Path(added[0].path).exists())

    def test_simultaneous_downloads_and_cancel(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            for name in ("a.part", "b.crdownload"):
                (folder / name).write_bytes(b"test")
            monitor = DownloadMonitor(folder)
            status = monitor.poll()
            self.assertEqual((status.count, status.size_bytes), (2, 8))
            (folder / "a.part").rename(folder / "a")
            (folder / "b.crdownload").unlink()
            self.assertEqual(monitor.poll().completed, 1)
            self.assertEqual(monitor.poll().completed, 0)

    def test_adjustment_steps(self):
        hud = SystemHUDMonitor()
        hud._has_wpctl = hud._has_brightnessctl = True
        self.assertEqual(hud.adjustment(False, -6.25)[-1], "6.25%-")
        self.assertEqual(hud.adjustment(True, 1.5)[-1], "+2%")
        with tempfile.TemporaryDirectory() as tmp:
            panel = Path(tmp) / "panel"
            panel.mkdir()
            (panel / "brightness").write_text("55")
            (panel / "max_brightness").write_text("100")
            self.assertEqual(hud.read_brightness(Path(tmp)), 55)

    def test_downloads_monitor_and_hud(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dl_dir = Path(tmp) / "Downloads"
            dl_dir.mkdir()
            part = dl_dir / "ubuntu.iso.crdownload"
            part.write_bytes(b"a" * 1024)

            mon = DownloadMonitor(dl_dir)
            st1 = mon.poll()
            self.assertTrue(st1.active)
            self.assertEqual(st1.filename, "ubuntu.iso")

            part.write_bytes(b"b" * 2048)
            self.assertEqual(mon.poll(rescan=False).size_bytes, 2048)
            part.unlink()
            (dl_dir / "next.part").touch()
            self.assertFalse(mon.poll(rescan=False).active)
            self.assertTrue(mon.poll().active)

            # Fake /sys/class/power_supply/BAT0
            ps = Path(tmp) / "power_supply" / "BAT0"
            ps.mkdir(parents=True)
            (ps / "capacity").write_text("87\n", encoding="utf-8")
            (ps / "status").write_text("Charging\n", encoding="utf-8")
            hud = SystemHUDMonitor(Path(tmp) / "power_supply")
            pct, charging = hud.read_battery()
            self.assertEqual(pct, 87)
            self.assertTrue(charging)

            self.assertEqual(friendly_player_name("org.mpris.MediaPlayer2.spotify"), "Spotify")
            self.assertEqual(
                friendly_player_name("org.mpris.MediaPlayer2.chromium.instance123"),
                "Chrome",
            )
            self.assertEqual(
                friendly_player_name("org.mpris.MediaPlayer2.zen.instance_1_42"),
                "Zen Browser",
            )
            self.assertEqual(
                friendly_player_name("org.mpris.MediaPlayer2.firefox.instance_1_42", "Zen Browser"),
                "Zen Browser",
            )

    def test_music_source_for_visualizer(self):
        ctrl = MprisController()
        browser = "org.mpris.MediaPlayer2.firefox"
        youtube = _parse_gdbus_metadata("{'xesam:url': <'https://music.youtube.com/watch?v=abc'>}")
        for bus, meta, source in (
            (browser, youtube, "youtube"),
            (browser, {"mpris:artUrl": "https://i.ytimg.com/vi/abc/hq.jpg"}, "youtube"),
            (browser, {"xesam:url": "https://open.spotify.com/track/1"}, "spotify"),
            ("org.mpris.MediaPlayer2.spotify", {}, "spotify"),
            (browser, {"xesam:url": "https://notyoutube.com/watch"}, ""),
        ):
            with self.subTest(bus=bus, meta=meta):
                self.assertEqual(ctrl._build_state(bus, "", "Playing", meta, 0).source, source)

    def test_mpris_live_stream_and_gdbus_parser(self) -> None:
        ctrl = MprisController()
        # Simulate YouTube Live stream in Zen Browser with inf/huge/missing length
        st = ctrl._build_state(
            bus_name="org.mpris.MediaPlayer2.zen.instance_1_99",
            identity="Zen Browser",
            status="Playing",
            meta={
                "xesam:title": "lofi hip hop radio - beats to relax/study to",
                "xesam:artist": ["Lofi Girl"],
                "mpris:artUrl": "file:///tmp/firefox-mpris/123.png",
                "mpris:length": float("inf"),
            },
            pos=0,
        )
        self.assertTrue(st.active)
        self.assertTrue(st.playing)
        self.assertTrue(st.is_live)
        self.assertEqual(st.player_name, "Zen Browser")
        self.assertEqual(st.artist, "Lofi Girl")

        # Verify gdbus fallback parser
        sample = (
            "({'PlaybackStatus': <'Playing'>, 'Metadata': <{'xesam:title': <'Live Stream'>, "
            "'xesam:artist': <['Channel']>, 'mpris:artUrl': <'https://i.ytimg.com/vi/abc/hq.jpg'>, "
            "'mpris:length': <int64 0>}>},)"
        )
        parsed = _parse_gdbus_metadata(sample)
        self.assertEqual(parsed["PlaybackStatus"], "Playing")
        self.assertEqual(parsed["xesam:title"], "Live Stream")
        self.assertEqual(parsed["xesam:artist"], ["Channel"])
        self.assertEqual(parsed["mpris:artUrl"], "https://i.ytimg.com/vi/abc/hq.jpg")

    def test_mpris_idle_dbus_does_not_spawn_gdbus(self) -> None:
        from unittest.mock import Mock, patch
        ctrl = MprisController()
        ctrl._has_gdbus = True
        ctrl._bus = Mock()
        ctrl._bus.list_names.return_value = ["org.freedesktop.DBus", "org.gnome.Shell"]
        with patch("subprocess.check_output") as run_gdbus:
            self.assertEqual(ctrl._list_players(), [])
            run_gdbus.assert_not_called()
            ctrl._bus.list_names.side_effect = RuntimeError("dbus down")
            run_gdbus.return_value = "(['org.mpris.MediaPlayer2.spotify'],)"
            self.assertEqual(ctrl._list_players(), ["org.mpris.MediaPlayer2.spotify"])
            run_gdbus.assert_called_once()


class TestDebPackage(unittest.TestCase):
    def test_deb_archive_structure_and_md5sums(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            deb_path = build_deb(Path(tmp) / "test.deb")
            raw = deb_path.read_bytes()
            self.assertTrue(raw.startswith(b"!<arch>\n"))

            # Parse ar members manually
            pos = 8
            members: dict[str, bytes] = {}
            while pos < len(raw):
                hdr = raw[pos : pos + 60]
                self.assertEqual(len(hdr), 60)
                self.assertEqual(hdr[58:60], b"`\n")
                name = hdr[0:16].decode("ascii").strip()
                size = int(hdr[48:58].decode("ascii").strip())
                pos += 60
                data = raw[pos : pos + size]
                self.assertEqual(len(data), size)
                pos += size + (size % 2)
                members[name] = data

            self.assertEqual(
                list(members.keys()),
                ["debian-binary", "control.tar.gz", "data.tar.gz"],
            )
            self.assertEqual(members["debian-binary"], b"2.0\n")

            # Verify control.tar.gz
            with tarfile.open(fileobj=io.BytesIO(members["control.tar.gz"]), mode="r:gz") as ctf:
                cnames = ctf.getnames()
                self.assertIn("./control", cnames)
                self.assertIn("./md5sums", cnames)
                self.assertIn("./postinst", cnames)
                control = ctf.extractfile("./control").read().decode("utf-8")
                self.assertIn("Package: notchhub", control)
                self.assertIn("Architecture: all", control)
                self.assertIn("python3-pyqt6", control)
                md5_text = ctf.extractfile("./md5sums").read().decode("utf-8")

            # Verify every md5sum matches data.tar.gz content
            expected_md5: dict[str, str] = {}
            for line in md5_text.strip().splitlines():
                digest, rel = line.split("  ", 1)
                expected_md5[rel] = digest

            with tarfile.open(fileobj=io.BytesIO(members["data.tar.gz"]), mode="r:gz") as dtf:
                found_files = {}
                for member in dtf.getmembers():
                    if member.isfile():
                        rel = member.name.lstrip("./")
                        content = dtf.extractfile(member).read()
                        found_files[rel] = hashlib.md5(content).hexdigest()

                self.assertEqual(expected_md5, found_files)
                self.assertIn("usr/bin/notchhub", found_files)
                self.assertIn("usr/lib/notchhub/notchhub/app.py", found_files)
                self.assertIn("usr/lib/notchhub/notchhub/session.py", found_files)
                self.assertIn("usr/share/applications/notchhub.desktop", found_files)
                self.assertIn("usr/share/icons/hicolor/scalable/apps/notchhub.svg", found_files)
                self.assertIn("usr/share/gnome-shell/extensions/notchhub-anchor@notchhub.local/extension.js", found_files)
                launcher = dtf.extractfile("./usr/bin/notchhub").read().decode("utf-8")
                self.assertNotIn("QT_QPA_PLATFORM=", launcher)


if __name__ == "__main__":
    unittest.main()
