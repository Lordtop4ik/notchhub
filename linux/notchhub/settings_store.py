"""Persistent configuration and XDG path management for NotchHub Linux."""

from __future__ import annotations

import json
import os
import uuid
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any


def xdg_config_dir() -> Path:
    base = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    d = base / "notchhub"
    d.mkdir(parents=True, exist_ok=True)
    return d


def xdg_data_dir() -> Path:
    base = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local" / "share"))
    d = base / "notchhub"
    d.mkdir(parents=True, exist_ok=True)
    return d


def autostart_desktop_path() -> Path:
    base = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    return base / "autostart" / "notchhub.desktop"


@dataclass
class NotchSettings:
    language: str = "en"
    updates: bool = True
    auto_download: bool = False
    dual_drop: bool = False
    enable_nook: bool = True
    widget_mirror: bool = False
    snappy: bool = False
    width_offset: int = 0
    content_padding: int = 16
    song_preview: bool = True
    volume_step: float = 6.25
    brightness_step: float = 6.25
    brightness_hud: bool = True
    brightness_all: bool = False
    crashes: bool = True
    analytics: bool = True
    reviewed: bool = False
    last_check: float = 0
    last_version: str = ""
    hover_to_open: bool = True
    hover_open_delay_ms: int = 160
    auto_open_tray_on_files: bool = True
    top_offset_px: int = 0  # 0 = top edge overlay; 32 = below GNOME top bar
    player_style: str = "classic"
    artwork_corner_radius: int = 5
    accent_theme: str = "Blue"
    live_music: bool = True
    live_timer: bool = True
    live_tray_badge: bool = True
    show_volume_hud: bool = True
    visualizer_style: str = "spectrograph"  # bars | wave | spectrograph | circle
    colored_visualizer: bool = True
    glass_opacity: float = 1.0
    ambient_glow: bool = False
    show_battery_hud: bool = True
    show_idle_clock: bool = True
    show_idle_date: bool = True
    clock_font_size: int = 16
    enable_notifications: bool = True
    show_track_progress: bool = True
    show_downloads_banner: bool = False
    launch_at_login: bool = False
    # Toggleable Nook widgets
    widget_music: bool = True
    widget_calendar: bool = False
    widget_notes: bool = False
    widget_timer: bool = False
    widget_tasks: bool = False
    widget_clipboard: bool = False
    widget_actions: bool = False

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> "NotchSettings":
        valid = {f.name for f in cls.__dataclass_fields__.values()}
        filtered = {k: v for k, v in data.items() if k in valid}
        return cls(**filtered)


class SettingsStore:
    def __init__(self, config_dir: Path | None = None) -> None:
        self._dir = config_dir or xdg_config_dir()
        self._dir.mkdir(parents=True, exist_ok=True)
        self._path = self._dir / "settings.json"
        self._identity = self._dir / "analytics-id"
        self.on_saved = None
        self.settings = self._load()

    @property
    def analytics_owner(self) -> bool:
        return (self._dir / "analytics-owner").is_file()

    def analytics_id(self) -> str | None:
        if not self.settings.analytics:
            return None
        try:
            if not self._identity.exists():
                with self._identity.open("x") as file:
                    file.write(uuid.uuid4().hex)
            return uuid.UUID(self._identity.read_text()).hex
        except (OSError, ValueError):
            return None

    def _load(self) -> NotchSettings:
        if not self._path.exists():
            return NotchSettings()
        try:
            raw = json.loads(self._path.read_text(encoding="utf-8"))
            if isinstance(raw, dict):
                return NotchSettings.from_dict(raw)
        except (OSError, json.JSONDecodeError, TypeError):
            pass
        return NotchSettings()

    def save(self) -> None:
        tmp = self._path.with_suffix(".tmp")
        tmp.write_text(
            json.dumps(self.settings.to_dict(), indent=2, ensure_ascii=False),
            encoding="utf-8",
        )
        tmp.replace(self._path)
        if not self.settings.analytics:
            self._identity.unlink(missing_ok=True)
        self._sync_autostart()
        if self.on_saved:
            self.on_saved()

    def reset(self) -> None:
        old = self.settings
        self.settings = NotchSettings(updates=old.updates, auto_download=old.auto_download, crashes=old.crashes, analytics=old.analytics, reviewed=old.reviewed,
                                      last_version=old.last_version)
        self.save()

    def _sync_autostart(self) -> None:
        desktop = autostart_desktop_path()
        try:
            if self.settings.launch_at_login:
                desktop.parent.mkdir(parents=True, exist_ok=True)
                desktop.write_text(
                    "[Desktop Entry]\n"
                    "Type=Application\n"
                    "Name=NotchHub\n"
                    "Comment=Interactive Notch Utility\n"
                    "Exec=notchhub\n"
                    "Icon=notchhub\n"
                    "Terminal=false\n"
                    "X-GNOME-Autostart-enabled=true\n",
                    encoding="utf-8",
                )
            elif desktop.exists():
                desktop.unlink()
        except OSError:
            pass
