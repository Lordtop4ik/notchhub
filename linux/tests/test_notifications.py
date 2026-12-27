from __future__ import annotations

import datetime
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from notchhub.notifications import NotificationStore, parse_notify_stream
from notchhub.settings_store import NotchSettings, SettingsStore

try:
    from PyQt6.QtWidgets import QApplication
    from notchhub.notch_window import NotchWindow

    HAS_QT = True
except ImportError:
    HAS_QT = False


SAMPLE_STREAM = """\
method call time=1700000001.100000 sender=:1.12 -> destination=:1.5 serial=7 path=/org/freedesktop/Notifications; interface=org.freedesktop.Notifications; member=Notify
   string "Telegram"
   uint32 0
   string "telegram"
   string "Alex"
   string "Привет! <b>Как дела?</b>"
   array [
   ]
   array [
      dict entry(
         string "urgency"
         variant             byte 2
      )
   ]
   int32 5000
method return time=1700000001.101000 sender=:1.5 -> destination=:1.12 serial=8 reply_serial=7
   uint32 42
method call time=1700000002.200000 sender=:1.20 -> destination=:1.5 serial=9 path=/org/freedesktop/Notifications; interface=org.freedesktop.Notifications; member=Notify
   string "App \\"X\\""
   uint32 0
   string ""
   string "Two line"
   string "line one
line two"
   array [
   ]
   array [
   ]
   int32 -1
"""


class NotificationParserTests(unittest.TestCase):
    def test_parse_notify_stream(self) -> None:
        items = parse_notify_stream(SAMPLE_STREAM)
        self.assertEqual(len(items), 2)
        self.assertEqual(items[0], ("Telegram", "Alex", "Привет! Как дела?", 2))
        self.assertEqual(items[1], ('App "X"', "Two line", "line one\nline two", 1))

    def test_store_lifecycle(self) -> None:
        store = NotificationStore(max_items=2)
        a = store.add("App1", "First", "body 1")
        b = store.add("App2", "Second", "body 2", urgency=2)
        c = store.add("App3", "Third", "body 3")

        self.assertEqual([x.id for x in store.items], [c.id, b.id])
        self.assertEqual(store.unread_count, 2)

        store.mark_all_read()
        self.assertEqual(store.unread_count, 0)

        store.remove(b.id)
        self.assertEqual([x.id for x in store.items], [c.id])
        self.assertNotEqual(a.id, c.id)

        store.clear()
        self.assertEqual(store.items, [])

    def test_settings_defaults(self) -> None:
        s = NotchSettings()
        self.assertTrue(s.show_idle_date)
        self.assertTrue(s.enable_notifications)


@unittest.skipUnless(HAS_QT, "PyQt6 unavailable")
class NotchWindowFeaturesTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls._app = QApplication.instance() or QApplication([])

    def test_idle_clock_includes_date_and_alerts_tab(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            store = SettingsStore(Path(tmp))
            store.settings.language = "ru"
            store.settings.enable_notifications = False  # don't spawn dbus-monitor in unit test
            store.settings.show_idle_clock = True
            store.settings.show_idle_date = True
            win = NotchWindow(store)
            try:
                now = datetime.datetime.now()
                text = win._format_idle_clock()
                self.assertIn(str(now.day), text)
                self.assertIn(now.strftime("%H:%M"), text)

                store.settings.show_idle_date = False
                self.assertEqual(win._format_idle_clock(), now.strftime("%H:%M"))

                store.settings.enable_notifications = True
                win._notif_monitor.add_notification("Mail", "New message", "Hello")
                self.assertEqual(win._notif_monitor.unread_count, 1)
                win._refresh_alerts_badge()
                self.assertIn("1", win._tab_buttons[3].text())

                win.select_tab(3)
                self.assertEqual(win._notif_monitor.unread_count, 0)
            finally:
                win.close()


if __name__ == "__main__":
    unittest.main()
