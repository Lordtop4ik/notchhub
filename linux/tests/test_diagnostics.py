import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from notchhub.diagnostics import newer_version, report
from notchhub.settings_store import SettingsStore


class DiagnosticsTests(unittest.TestCase):
    def test_trace_has_no_message_path_or_locals(self):
        def fail():
            raise ValueError("private-token")

        try:
            fail()
        except ValueError as exc:
            event = report(type(exc), exc.__traceback__, ["launch", "private-token"])
        raw = json.dumps(event)
        self.assertNotIn("private-token", raw)
        self.assertNotIn(__file__, raw)
        frames = event["exception"]["values"][0]["stacktrace"]["frames"]
        self.assertEqual(frames[-1]["function"], "fail")
        self.assertEqual(len(frames), 2)

    def test_opt_out_survives_reload_and_reset(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(SettingsStore, "_sync_autostart"):
            store = SettingsStore(Path(tmp))
            s = store.settings
            self.assertTrue(s.updates and s.analytics and s.crashes)
            s.analytics = s.crashes = s.updates = False
            s.install_id = "old"
            store.save()
            store = SettingsStore(Path(tmp))
            self.assertFalse(store.settings.updates)
            store.reset()
            self.assertFalse(store.settings.analytics)
            self.assertFalse(store.settings.crashes)
            self.assertFalse(store.settings.install_id)

    def test_only_newer_linux_packages(self):
        self.assertIsNone(newer_version([{"name":"notchhub_0.0.1_all.deb"}, {"name":"mac.dmg"}]))
        self.assertEqual(newer_version([{"name":"notchhub_9.0.0_all.deb"}]), "9.0.0")
