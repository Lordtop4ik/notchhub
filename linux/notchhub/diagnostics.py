"""Small allowlisted reports. Never serialize exception text, locals or file paths."""
import json
import platform
import re
import sys
import threading
import time
import uuid
from collections import deque
from pathlib import Path
from urllib.request import Request, urlopen

from . import __version__
from .settings_store import xdg_data_dir

FEATURES = ("widget_music", "widget_calendar", "widget_notes", "widget_timer",
            "widget_tasks", "widget_clipboard", "widget_actions", "show_downloads_banner")
EVENTS = (*FEATURES, "tray_add", "launch", "onboarding_completed", "updated")
NOTICE = ("Crash reports stay on this device unless Sentry is configured. PostHog counts launches, "
          "updates and feature use with a random installation ID, reset when analytics is off. With both options enabled it also "
          "counts crashes. No file paths or content are sent.")


def report(error, tb, crumbs):
    frames = []
    while tb:
        code = tb.tb_frame.f_code
        source = Path(code.co_filename)
        own = source.parent == Path(__file__).parent and source.suffix == ".py"
        frames.append({"module": source.stem if own and source.stem.isidentifier() else "external",
                       "function": code.co_name if code.co_name.isidentifier() else "anonymous",
                       "lineno": tb.tb_lineno, "in_app": own})
        tb = tb.tb_next
    name = error.__name__ if error.__module__ == "builtins" else "ApplicationError"
    return {"platform": "python", "level": "fatal", "release": f"notchhub@{__version__}",
            "dist": __version__, "timestamp": time.time(),
            "contexts": {"os": {"name": "Linux", "version": re.match(r"[0-9.]*", platform.release())[0]},
                         "device": {"arch": platform.machine()}},
            "exception": {"values": [{"type": name, "stacktrace": {"frames": frames},
                                      "mechanism": {"type": "excepthook", "handled": False}}]},
            "breadcrumbs": {"values": [{"category": "app", "message": e} for e in crumbs if e in EVENTS]}}


def newer_version(assets):
    versions = [tuple(map(int, match[1].split("."))) for a in assets
                if (match := re.fullmatch(r"notchhub_(\d+\.\d+\.\d+)_all\.deb", a["name"]))]
    if versions and max(versions) > tuple(map(int, __version__.split("."))):
        return ".".join(map(str, max(versions)))


def linux_release_version(releases):
    return newer_version([asset for release in releases
                          if not release.get("draft") and release["tag_name"].startswith("linux-v")
                          for asset in release["assets"]])


class Diagnostics:
    def __init__(self, store, tray):
        from PyQt6.QtNetwork import QNetworkAccessManager
        from PyQt6.QtCore import QTimer
        from .updater import Updater
        self.store = store
        self.tray = tray
        self.network = QNetworkAccessManager(tray)
        config = Path(__file__).with_name("telemetry.json")
        self.config = json.loads(config.read_text()) if config.exists() else {}
        self.pending = set()
        self.crumbs = deque(maxlen=16)
        self.previous = store.settings.to_dict()
        self.folder = xdg_data_dir() / "reports"
        self.updater = Updater(store, tray, self.network)
        self.timer = QTimer(tray)
        self.timer.timeout.connect(self.updater.check)
        self.timer.start(3600000)
        store.on_saved = self.changed
        self.changed()
        self.updater.check()
        self.event("launch")

    def changed(self):
        s = self.store.settings
        old, self.previous = self.previous, s.to_dict()
        if not s.analytics:
            for reply in list(self.pending):
                reply.abort()
        if not s.crashes:
            self.crumbs.clear()
            for item in self.folder.glob("*.json"):
                item.unlink(missing_ok=True)
        for key in FEATURES:
            if not old[key] and self.previous[key]:
                self.event(key)
        if not old["updates"] and s.updates:
            self.updater.check()
        cancel_download = old["auto_download"] and not s.auto_download and self.updater.version
        if (not s.updates or cancel_download) and self.updater.automatic_reply is not None:
            self.updater.automatic_reply.abort()

    def event(self, name):
        from PyQt6.QtCore import QUrl
        from PyQt6.QtNetwork import QNetworkRequest
        s = self.store.settings
        if name not in EVENTS:
            return
        if s.crashes:
            self.crumbs.append(name)
        event = self._analytics_event(name)
        if not event:
            return
        url, data = event
        req = QNetworkRequest(QUrl(url))
        req.setRawHeader(b"Content-Type", b"application/json")
        req.setTransferTimeout(10000)
        reply = self.network.post(req, data)
        self.pending.add(reply)
        reply.finished.connect(lambda: self.pending.discard(reply))
        reply.finished.connect(reply.deleteLater)

    def _analytics_event(self, name):
        if not self.store.settings.analytics or not self.config.get("PostHogKey"):
            return None
        if name == "crash_detected":
            if not self.store.settings.crashes:
                return None
        elif name not in EVENTS:
            return None
        installation_id = self.store.analytics_id()
        if not installation_id:
            return None
        region = self.config["PostHogRegion"]
        payload = {"api_key": self.config["PostHogKey"], "event": name,
                   "properties": {"distinct_id": installation_id, "id_scope": "installation",
                                  "is_owner": self.store.analytics_owner, "$process_person_profile": False,
                                  "$geoip_disable": True, "$ip": "0.0.0.0", "version": __version__,
                                  "build": __version__, "platform": "Linux"}}
        return f"https://{region}.i.posthog.com/i/v0/e/", json.dumps(payload).encode()

    def capture(self, error, tb):
        if not self.store.settings.crashes or issubclass(error, (KeyboardInterrupt, SystemExit)):
            return
        try:
            event_id = uuid.uuid4().hex
            data = json.dumps(report(error, tb, tuple(self.crumbs))).encode()
            self.folder.mkdir(mode=0o700, exist_ok=True)
            (self.folder / f"{event_id}.json").write_bytes(data)
            # A failing worker cannot rely on the Qt event loop for delivery.
            event = self._analytics_event("crash_detected")
            if event:
                url, payload = event
                try:
                    with urlopen(Request(url, payload, {"Content-Type": "application/json"}), timeout=3):
                        pass
                except OSError:
                    pass
            dsn = self.config.get("SentryDSN")
            if dsn and self.store.settings.crashes:
                key, location = dsn.removeprefix("https://").split("@")
                host, project = location.split("/")
                header = json.dumps({"dsn": dsn, "event_id": event_id}).encode()
                body = header + b'\n{"type":"event"}\n' + data
                url = f"https://{host}/api/{project}/envelope/?sentry_key={key}&sentry_version=7"
                with urlopen(Request(url, body, {"Content-Type": "application/x-sentry-envelope"}), timeout=3):
                    pass
        except Exception:
            pass  # Preserve the original exception even if reporting fails.

    def install(self):
        original, thread_hook = sys.excepthook, threading.excepthook

        def main_hook(kind, value, tb):
            self.capture(kind, tb)
            original(kind, value, tb)

        def worker_hook(args):
            self.capture(args.exc_type, args.exc_traceback)
            thread_hook(args)

        sys.excepthook = main_hook
        threading.excepthook = worker_hook

    def close(self):
        self.updater.close()
        for reply in list(self.pending):
            reply.abort()
        self.pending.clear()
        self.network.clearConnectionCache()
