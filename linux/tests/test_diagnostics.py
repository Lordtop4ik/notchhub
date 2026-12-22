import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from notchhub.diagnostics import linux_release_version, newer_version, report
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
            self.assertNotIn("install_id", s.to_dict())
            store.save()
            store = SettingsStore(Path(tmp))
            self.assertFalse(store.settings.updates)
            store.reset()
            self.assertFalse(store.settings.analytics)
            self.assertFalse(store.settings.crashes)
            self.assertFalse(store.settings.updates)

    def test_installation_survives_restart_and_resets_on_opt_out(self):
        from notchhub.diagnostics import Diagnostics
        with tempfile.TemporaryDirectory() as tmp, patch.object(SettingsStore, "_sync_autostart"):
            client = Diagnostics.__new__(Diagnostics)
            client.config = {"PostHogKey": "phc_test", "PostHogRegion": "eu"}

            def launch():
                client.store = SettingsStore(Path(tmp))
                return json.loads(client._analytics_event("launch")[1])["properties"]

            first = launch()
            self.assertEqual(first["id_scope"], "installation")
            self.assertFalse(first["is_owner"])
            (Path(tmp) / "analytics-owner").touch()
            self.assertEqual(launch()["distinct_id"], first["distinct_id"])
            self.assertTrue(launch()["is_owner"])
            client.store.settings.analytics = False
            client.store.save()
            self.assertIsNone(client._analytics_event("launch"))
            client.store.settings.analytics = True
            client.store.save()
            self.assertNotEqual(launch()["distinct_id"], first["distinct_id"])

    def test_linux_channel_includes_prerelease_and_ignores_dev(self):
        releases = [{"tag_name": tag, "prerelease": True, "draft": draft,
                     "assets": [{"name": f"notchhub_{n}.0.0_all.deb"}]}
                    for tag, n, draft in [("linux-v4.0.0", 4, False), ("v1.0.0-dev", 9, False),
                                          ("linux-v5.0.0", 5, True), ("v6.0.0", 6, False)]]
        self.assertEqual(linux_release_version(releases), "4.0.0")

    def test_only_newer_linux_packages(self):
        self.assertIsNone(newer_version([{"name":"notchhub_0.0.1_all.deb"}, {"name":"mac.dmg"}]))
        self.assertEqual(newer_version([{"name":"notchhub_9.0.0_all.deb"}]), "9.0.0")

    def test_only_send_crash_count_when_both_switches_are_on(self):
        from notchhub.diagnostics import Diagnostics
        with tempfile.TemporaryDirectory() as tmp, patch("notchhub.diagnostics.urlopen") as send:
            client = Diagnostics.__new__(Diagnostics)
            client.store = SettingsStore(Path(tmp))
            client.config = {"PostHogKey": "phc_test", "PostHogRegion": "eu"}
            client.folder = Path(tmp) / "reports"
            client.crumbs = ["tray_add"]
            client.capture(RuntimeError, None)
            send.assert_called_once()
            event = json.loads(send.call_args.args[0].data)
            self.assertEqual(event["event"], "crash_detected")
            self.assertNotIn("RuntimeError", str(event))
            self.assertNotIn("tray_add", str(event))
            client.store.settings.analytics = False
            client.capture(RuntimeError, None)
            client.store.settings.analytics = True
            client.store.settings.crashes = False
            client.capture(RuntimeError, None)
            send.assert_called_once()
            self.assertEqual(len(list(client.folder.glob("*.json"))), 2)
