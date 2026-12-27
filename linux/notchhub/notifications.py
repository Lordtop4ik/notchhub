"""Desktop notification listener and in-memory store for NotchHub Linux.

Uses ``dbus-monitor`` on the user's session bus to observe incoming
``org.freedesktop.Notifications.Notify`` calls without replacing GNOME Shell's
own notification server.
"""

from __future__ import annotations

import datetime
import re
import time
from dataclasses import dataclass, field
from typing import Callable

try:
    from PyQt6.QtCore import QObject, QProcess, pyqtSignal
except ImportError:  # pragma: no cover - allows headless unit testing without PyQt6
    QObject = object  # type: ignore[misc,assignment]
    QProcess = None  # type: ignore[assignment]
    pyqtSignal = None  # type: ignore[assignment]


_HEADER_RE = re.compile(r"^method call .*member=Notify\b")
_STRING_START_RE = re.compile(r'^\s*string "(.*)')
_UINT32_RE = re.compile(r"^\s*uint32 (\d+)")
_INT32_RE = re.compile(r"^\s*int32 (-?\d+)")
_URGENCY_BYTE_RE = re.compile(r"^\s*variant\s+byte (\d+)")


@dataclass
class NotificationItem:
    id: int
    app_name: str
    summary: str
    body: str
    timestamp: datetime.datetime = field(default_factory=datetime.datetime.now)
    urgency: int = 1  # 0=low, 1=normal, 2=critical
    read: bool = False

    @property
    def time_text(self) -> str:
        return self.timestamp.strftime("%H:%M")


def _unescape_dbus_string(value: str) -> str:
    return (
        value.replace(r"\\", "\x00")
        .replace(r"\"", '"')
        .replace(r"\n", "\n")
        .replace(r"\t", "\t")
        .replace(r"\r", "\r")
        .replace("\x00", "\\")
    )


def _strip_html(text: str) -> str:
    """Remove simple Pango/HTML markup used by some desktop apps in notification bodies."""
    return re.sub(r"<[^>]+>", "", text).strip()


class NotifyStreamParser:
    """Incremental parser for ``dbus-monitor`` Notify method call output."""

    def __init__(self, on_notify: Callable[[str, str, str, int], None]) -> None:
        self._on_notify = on_notify
        self._reset()

    def _reset(self) -> None:
        self._in_call = False
        self._depth = 0
        self._top_strings: list[str] = []
        self._urgency = 1
        self._expect_urgency = False
        self._in_string = False
        self._string_buf = ""
        self._string_top_level = False
        self._saw_shell_forward = False

    def feed_line(self, line: str) -> None:
        raw = line.rstrip("\r\n")

        if self._in_string:
            if raw.endswith('"') and not _ends_with_escaped_quote(raw):
                self._string_buf += "\n" + raw[:-1]
                self._in_string = False
                self._finish_string(_unescape_dbus_string(self._string_buf))
            else:
                self._string_buf += "\n" + raw
            return

        if _HEADER_RE.match(raw):
            self._flush()
            self._in_call = True
            return

        if not self._in_call:
            return

        if raw.startswith(("method call ", "method return ", "signal ", "error ")):
            self._flush()
            return

        stripped = raw.strip()
        if stripped.startswith("array [") or stripped.startswith("struct {") or stripped.startswith("dict entry("):
            if not (stripped.endswith("]") or stripped.endswith("}") or stripped.endswith(")")):
                self._depth += 1
            return
        if stripped in ("]", "}", ")") and self._depth > 0:
            self._depth -= 1
            self._expect_urgency = False
            return

        if self._depth == 0:
            m = _STRING_START_RE.match(raw)
            if m:
                rest = m.group(1)
                if rest.endswith('"') and not _ends_with_escaped_quote(rest):
                    self._finish_string(_unescape_dbus_string(rest[:-1]), top_level=True)
                else:
                    self._in_string = True
                    self._string_buf = rest
                    self._string_top_level = True
                return
            if _UINT32_RE.match(raw):
                return
            if _INT32_RE.match(raw) and len(self._top_strings) >= 4:
                self._flush()
                return
        else:
            m = _STRING_START_RE.match(raw)
            if m:
                rest = m.group(1)
                if rest.endswith('"') and not _ends_with_escaped_quote(rest):
                    self._finish_string(_unescape_dbus_string(rest[:-1]), top_level=False)
                else:
                    self._in_string = True
                    self._string_buf = rest
                    self._string_top_level = False
                return
            if self._expect_urgency:
                um = _URGENCY_BYTE_RE.match(raw)
                if um:
                    self._urgency = min(2, max(0, int(um.group(1))))
                    self._expect_urgency = False

    def flush(self) -> None:
        self._flush()

    def _finish_string(self, value: str, top_level: bool | None = None) -> None:
        is_top = self._string_top_level if top_level is None else top_level
        if is_top:
            self._top_strings.append(value)
        elif value == "urgency":
            self._expect_urgency = True
        elif value in ("x-shell-sender", "x-shell-sender-pid"):
            self._saw_shell_forward = True

    def _flush(self) -> None:
        if not self._in_call:
            return
        if self._saw_shell_forward:
            self._reset()
            return
        # Notify signature: (app_name, replaces_id, app_icon, summary, body, actions, hints, expire_timeout)
        if len(self._top_strings) >= 4:
            app_name = self._top_strings[0].strip() or "Notification"
            summary = self._top_strings[2].strip()
            body = _strip_html(self._top_strings[3]) if len(self._top_strings) >= 4 else ""
            if summary or body:
                self._on_notify(app_name, summary or app_name, body, self._urgency)
        self._reset()


def _ends_with_escaped_quote(text: str) -> bool:
    if not text.endswith('"'):
        return False
    backslashes = 0
    for ch in reversed(text[:-1]):
        if ch == "\\":
            backslashes += 1
        else:
            break
    return backslashes % 2 == 1


def parse_notify_stream(text: str) -> list[tuple[str, str, str, int]]:
    """Parse a complete chunk of ``dbus-monitor`` output into notification tuples."""
    results: list[tuple[str, str, str, int]] = []
    parser = NotifyStreamParser(lambda a, s, b, u: results.append((a, s, b, u)))
    for line in text.splitlines():
        parser.feed_line(line)
    parser.flush()
    return results


class NotificationStore:
    """In-memory ring buffer of captured notifications."""

    def __init__(self, max_items: int = 50) -> None:
        self._max_items = max_items
        self._next_id = 1
        self._last_key: tuple[str, str, str] | None = None
        self._last_time: float = 0.0
        self.items: list[NotificationItem] = []

    @property
    def unread_count(self) -> int:
        return sum(1 for item in self.items if not item.read)

    def add(self, app_name: str, summary: str, body: str = "", urgency: int = 1) -> NotificationItem:
        app_clean = app_name.strip() or "Notification"
        sum_clean = summary.strip()
        body_clean = body.strip()
        now_m = time.monotonic()
        key = (app_clean, sum_clean, body_clean)
        if self.items and key == self._last_key and (now_m - self._last_time) < 1.5:
            return self.items[0]
        self._last_key = key
        self._last_time = now_m
        item = NotificationItem(
            id=self._next_id,
            app_name=app_clean,
            summary=sum_clean,
            body=body_clean,
            urgency=urgency,
        )
        self._next_id += 1
        self.items.insert(0, item)
        if len(self.items) > self._max_items:
            del self.items[self._max_items :]
        return item

    def remove(self, item_id: int) -> None:
        self.items = [item for item in self.items if item.id != item_id]

    def mark_all_read(self) -> None:
        for item in self.items:
            item.read = True

    def clear(self) -> None:
        self.items.clear()


if pyqtSignal is not None:

    class NotificationMonitor(QObject):
        """Listens to session D-Bus notifications via ``dbus-monitor``."""

        notifications_changed = pyqtSignal()
        notification_received = pyqtSignal(object)

        def __init__(self, max_items: int = 50, parent: QObject | None = None) -> None:
            super().__init__(parent)
            self.store = NotificationStore(max_items=max_items)
            self._parser = NotifyStreamParser(self._on_parsed)
            self._buffer = ""
            self._process = QProcess(self)
            self._process.setProcessChannelMode(QProcess.ProcessChannelMode.MergedChannels)
            self._process.readyReadStandardOutput.connect(self._on_output)
            self._running = False

        @property
        def items(self) -> list[NotificationItem]:
            return self.store.items

        @property
        def unread_count(self) -> int:
            return self.store.unread_count

        def start(self) -> None:
            if self._running:
                return
            self._running = True
            self._process.start(
                "dbus-monitor",
                [
                    "--session",
                    "type='method_call',interface='org.freedesktop.Notifications',member='Notify'",
                ],
            )

        def stop(self) -> None:
            self._running = False
            if self._process.state() != QProcess.ProcessState.NotRunning:
                self._process.terminate()
                if not self._process.waitForFinished(300):
                    self._process.kill()
                    self._process.waitForFinished(200)

        def _on_output(self) -> None:
            data = bytes(self._process.readAllStandardOutput()).decode("utf-8", errors="replace")
            self._buffer += data
            while "\n" in self._buffer:
                line, self._buffer = self._buffer.split("\n", 1)
                self._parser.feed_line(line)

        def _on_parsed(self, app_name: str, summary: str, body: str, urgency: int) -> None:
            self.add_notification(app_name, summary, body, urgency)

        def add_notification(
            self, app_name: str, summary: str, body: str = "", urgency: int = 1
        ) -> NotificationItem:
            item = self.store.add(app_name, summary, body, urgency)
            self.notification_received.emit(item)
            self.notifications_changed.emit()
            return item

        def remove(self, item_id: int) -> None:
            self.store.remove(item_id)
            self.notifications_changed.emit()

        def mark_all_read(self) -> None:
            if self.store.unread_count:
                self.store.mark_all_read()
                self.notifications_changed.emit()

        def clear(self) -> None:
            if self.store.items:
                self.store.clear()
                self.notifications_changed.emit()
