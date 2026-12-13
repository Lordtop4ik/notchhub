"""Linux system integrations: MPRIS media, Downloads monitor, Battery & Volume HUD."""

from __future__ import annotations

import ast
import os
import re
import shutil
import subprocess
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any


# ---------------------------------------------------------------------------
# MPRIS Media Controller (D-Bus + gdbus fallback)
# ---------------------------------------------------------------------------

MAX_REASONABLE_LENGTH_US = 86_400_000_000  # 24h in microseconds


def _safe_int(val: Any, default: int = 0) -> int:
    if val is None:
        return default
    try:
        f = float(val)
        if f != f or f == float("inf") or f == float("-inf"):
            return default
        return int(f)
    except (TypeError, ValueError, OverflowError):
        return default


def _safe_artists(val: Any) -> str:
    if val is None:
        return ""
    if isinstance(val, str):
        return val
    try:
        return ", ".join(str(a) for a in val if str(a).strip())
    except TypeError:
        return str(val)


@dataclass
class MediaState:
    active: bool = False
    playing: bool = False
    title: str = ""
    artist: str = ""
    album: str = ""
    art_url: str = ""
    player_name: str = ""
    bus_name: str = ""
    length_us: int = 0
    position_us: int = 0
    is_live: bool = False
    track_id: str = ""
    can_seek: bool = True
    source: str = ""

    @property
    def progress(self) -> float:
        if self.is_live or self.length_us <= 0:
            return 0.0
        return max(0.0, min(1.0, self.position_us / self.length_us))


def friendly_player_name(bus_name: str, identity: str = "") -> str:
    """Convert org.mpris.MediaPlayer2.spotify -> Spotify (preferring MPRIS Identity)."""
    if identity and identity.strip():
        return identity.strip()
    short = bus_name.replace("org.mpris.MediaPlayer2.", "")
    base = short.split(".")[0]
    mapping = {
        "spotify": "Spotify",
        "chromium": "Chrome",
        "chrome": "Chrome",
        "firefox": "Firefox",
        "zen": "Zen Browser",
        "zen-browser": "Zen Browser",
        "librewolf": "LibreWolf",
        "brave": "Brave",
        "vivaldi": "Vivaldi",
        "opera": "Opera",
        "edge": "Edge",
        "yandex": "Yandex Music",
        "vlc": "VLC",
        "rhythmbox": "Rhythmbox",
        "mpv": "mpv",
        "amberol": "Amberol",
        "plasma-browser-integration": "Browser",
    }
    return mapping.get(base.lower(), base.capitalize() if base else "Media")


def _parse_gdbus_metadata(text: str) -> dict[str, Any]:
    """Extract key fields from gdbus GetAll/Get output for MPRIS Player."""
    out: dict[str, Any] = {}
    m_status = re.search(r"'PlaybackStatus':\s*<'([^']+)'>", text)
    if m_status:
        out["PlaybackStatus"] = m_status.group(1)

    # GLib can use double quotes for strings containing apostrophes.
    quoted = r"""'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*" """.strip()
    for key in ("xesam:title", "xesam:url", "xesam:album", "mpris:artUrl", "xesam:artist", "xesam:albumArtist"):
        match = re.search(rf"'{key}':\s*<({quoted}|\[.*?\])>", text, re.S)
        if match:
            try:
                out[key] = ast.literal_eval(match.group(1))
            except (ValueError, SyntaxError):
                continue

    track = re.search(r"'mpris:trackid':\s*<(?:objectpath\s+)?'([^']+)'>", text)
    if track:
        out["mpris:trackid"] = track.group(1)
    seek = re.search(r"'CanSeek':\s*<(true|false)>", text)
    if seek:
        out["CanSeek"] = seek.group(1) == "true"

    m_len = re.search(r"'mpris:length':\s*<(?:int64|uint64|int32|double)?\s*(-?\d+(?:\.\d+)?)>", text)
    if m_len:
        out["mpris:length"] = _safe_int(m_len.group(1), 0)

    m_pos = re.search(r"'Position':\s*<(?:int64|uint64|int32)?\s*(-?\d+)>", text)
    if m_pos:
        out["Position"] = _safe_int(m_pos.group(1), 0)

    return out


class MprisController:
    """Reads and controls active Linux media players over D-Bus MPRIS2 (with gdbus fallback)."""

    def __init__(self, debug: bool = False) -> None:
        self._bus: Any = None
        self._dbus_mod: Any = None
        self._has_gdbus = shutil.which("gdbus") is not None
        self._debug = debug or bool(os.environ.get("NOTCHHUB_DEBUG"))
        self._last_playing_ts: float = 0.0
        self._last_state = MediaState()
        self._init_dbus()

    def _log(self, msg: str) -> None:
        if self._debug:
            print(f"[NotchHub MPRIS] {msg}", flush=True)

    def _init_dbus(self) -> None:
        try:
            import dbus  # type: ignore

            self._dbus_mod = dbus
            self._bus = dbus.SessionBus()
        except Exception as exc:
            self._log(f"dbus-python init failed ({exc}), will use gdbus fallback")
            self._bus = None
            self._dbus_mod = None

    def _list_players(self) -> list[str]:
        if self._bus is not None:
            try:
                names = self._bus.list_names()
                found = [
                    str(n)
                    for n in names
                    if str(n).startswith("org.mpris.MediaPlayer2.")
                ]
                if found:
                    return found
            except Exception as exc:
                self._log(f"dbus list_names error: {exc}")

        # Fallback via gdbus (same GLib D-Bus stack used by Ubuntu GNOME shell)
        if self._has_gdbus:
            try:
                out = subprocess.check_output(
                    [
                        "gdbus",
                        "call",
                        "--session",
                        "--dest",
                        "org.freedesktop.DBus",
                        "--object-path",
                        "/org/freedesktop/DBus",
                        "--method",
                        "org.freedesktop.DBus.ListNames",
                    ],
                    text=True,
                    timeout=0.8,
                    stderr=subprocess.DEVNULL,
                )
                return re.findall(r"'(org\.mpris\.MediaPlayer2\.[^']+)'", out)
            except Exception as exc:
                self._log(f"gdbus ListNames error: {exc}")
        return []

    def poll(self) -> MediaState:
        players = self._list_players()
        if not players:
            return self._fallback_or_idle()

        candidates: list[MediaState] = []
        for bus_name in players:
            state = self._read_player(bus_name)
            if state is not None and state.active:
                candidates.append(state)

        if not candidates:
            return self._fallback_or_idle()

        # Rank: Playing with title > Playing > Paused with title > anything else
        candidates.sort(
            key=lambda c: (
                1 if c.playing else 0,
                1 if c.title and c.title != c.player_name else 0,
                1 if c.bus_name == self._last_state.bus_name else 0,
                1 if bool(c.art_url) else 0,
            ),
            reverse=True,
        )
        chosen = candidates[0]

        now = time.monotonic()
        if chosen.playing:
            self._last_playing_ts = now
            self._last_state = chosen
            return chosen

        if now - self._last_playing_ts <= 8.0 and chosen.title:
            self._last_state = chosen
            return chosen

        self._last_state = chosen
        return chosen

    def _fallback_or_idle(self) -> MediaState:
        self._last_state = MediaState()
        return self._last_state

    def _read_player(self, bus_name: str) -> MediaState | None:
        state = self._read_player_dbus(bus_name)
        if state is not None:
            return state
        return self._read_player_gdbus(bus_name)

    def _read_player_dbus(self, bus_name: str) -> MediaState | None:
        if self._bus is None or self._dbus_mod is None:
            return None
        try:
            obj = self._bus.get_object(bus_name, "/org/mpris/MediaPlayer2")
            props = self._dbus_mod.Interface(obj, "org.freedesktop.DBus.Properties")

            identity = ""
            try:
                identity = str(props.Get("org.mpris.MediaPlayer2", "Identity"))
            except Exception:
                pass

            all_props: dict[str, Any] = {}
            try:
                all_props = dict(props.GetAll("org.mpris.MediaPlayer2.Player"))
            except Exception:
                # Fallback to individual Get calls if GetAll is not supported
                try:
                    all_props["PlaybackStatus"] = props.Get("org.mpris.MediaPlayer2.Player", "PlaybackStatus")
                except Exception:
                    pass
                try:
                    all_props["Metadata"] = props.Get("org.mpris.MediaPlayer2.Player", "Metadata")
                except Exception:
                    pass

            status = str(all_props.get("PlaybackStatus", "")).strip()
            meta = all_props.get("Metadata") or {}
            pos = _safe_int(all_props.get("Position"), 0)
            if pos == 0:
                try:
                    pos = _safe_int(props.Get("org.mpris.MediaPlayer2.Player", "Position"), 0)
                except Exception:
                    pass

            return self._build_state(bus_name, identity, status, meta, pos, bool(all_props.get("CanSeek", True)))
        except Exception as exc:
            self._log(f"dbus read failed for {bus_name}: {exc}")
            return None

    def _read_player_gdbus(self, bus_name: str) -> MediaState | None:
        if not self._has_gdbus:
            return None
        try:
            out = subprocess.check_output(
                [
                    "gdbus",
                    "call",
                    "--session",
                    "--dest",
                    bus_name,
                    "--object-path",
                    "/org/mpris/MediaPlayer2",
                    "--method",
                    "org.freedesktop.DBus.Properties.GetAll",
                    "org.mpris.MediaPlayer2.Player",
                ],
                text=True,
                timeout=0.8,
                stderr=subprocess.DEVNULL,
            )
            parsed = _parse_gdbus_metadata(out)
            status = str(parsed.get("PlaybackStatus", ""))
            return self._build_state(
                bus_name,
                "",
                status,
                parsed,
                _safe_int(parsed.get("Position"), 0),
                parsed.get("CanSeek", True),
            )
        except Exception as exc:
            self._log(f"gdbus read failed for {bus_name}: {exc}")
            return None

    def _build_state(
        self,
        bus_name: str,
        identity: str,
        status: str,
        meta: Any,
        pos: int,
        can_seek: bool = True,
    ) -> MediaState:
        is_playing = status.lower() == "playing"
        title = str(meta.get("xesam:title", "") or "").strip() if hasattr(meta, "get") else ""
        artist = _safe_artists(meta.get("xesam:artist") or meta.get("xesam:albumArtist")) if hasattr(meta, "get") else ""
        album = str(meta.get("xesam:album", "") or "").strip() if hasattr(meta, "get") else ""
        art_url = str(meta.get("mpris:artUrl", "") or "").strip() if hasattr(meta, "get") else ""
        raw_len = _safe_int(meta.get("mpris:length"), 0) if hasattr(meta, "get") else 0

        # Live streams (e.g. YouTube Live in Zen/Firefox) report 0, negative, or huge length
        is_live = is_playing and (raw_len <= 0 or raw_len > MAX_REASONABLE_LENGTH_US)
        length_us = 0 if is_live else max(0, raw_len)

        track_id = str(meta.get("mpris:trackid") or "") if hasattr(meta, "get") else ""
        if not re.fullmatch(r"/(?:[A-Za-z0-9_]+(?:/[A-Za-z0-9_]+)*)?", track_id):
            track_id = ""
        player_name = friendly_player_name(bus_name, identity)
        url = str(meta.get("xesam:url") or "") if hasattr(meta, "get") else ""
        player = f"{bus_name} {player_name}".lower()
        browser = any(name in player for name in (
            "firefox", "zen", "librewolf", "chrom", "brave", "vivaldi", "opera", "edge", "browser"
        ))
        source = ""
        if "spotify" in player or re.match(r"https?://open[.]spotify[.]com/", url, re.I):
            source = "spotify"
        elif ("youtube" in player or
              re.match(r"https?://(?:[\w-]+[.])*(?:youtube[.]com|youtu[.]be|ytimg[.]com)/", url, re.I) or
              re.match(r"https?://(?:[\w-]+[.])*ytimg[.]com/", art_url, re.I) or
              (browser and "youtube" in f"{title} {artist} {album}".lower())):
            source = "youtube"
        return MediaState(
            source=source,
            active=status.lower() != "stopped" and bool(title or is_playing or status.lower() == "paused"),
            playing=is_playing,
            title=title or player_name,
            artist=artist,
            album=album,
            art_url=art_url,
            player_name=player_name,
            bus_name=bus_name,
            length_us=length_us,
            position_us=max(0, pos),
            is_live=is_live,
            track_id=track_id,
            can_seek=can_seek,
        )

    def _call_player(self, method: str, *args: Any) -> None:
        bus_name = self._last_state.bus_name
        if not bus_name:
            return
        interface = "org.mpris.MediaPlayer2" if method == "Raise" else "org.mpris.MediaPlayer2.Player"
        if self._bus is not None and self._dbus_mod is not None:
            try:
                obj = self._bus.get_object(bus_name, "/org/mpris/MediaPlayer2")
                iface = self._dbus_mod.Interface(obj, interface)
                if method == "SetPosition":
                    iface.SetPosition(self._dbus_mod.ObjectPath(args[0]), self._dbus_mod.Int64(args[1]))
                elif method == "Seek":
                    iface.Seek(self._dbus_mod.Int64(args[0]))
                else:
                    getattr(iface, method)(*args)
                return
            except Exception as exc:
                self._log(f"dbus call {method} failed: {exc}")
                if method == "SetPosition" and getattr(exc, "get_dbus_name", lambda: "")() in (
                    "org.freedesktop.DBus.Error.UnknownMethod", "org.freedesktop.DBus.Error.NotSupported"
                ):
                    self._call_player("Seek", args[1] - self._last_state.position_us)
                    return

        if self._has_gdbus:
            try:
                cmd = [
                    "gdbus",
                    "call",
                    "--session",
                    "--dest",
                    bus_name,
                    "--object-path",
                    "/org/mpris/MediaPlayer2",
                    "--method",
                    f"{interface}.{method}",
                ] + (["--"] if args else []) + [str(a) for a in args]
                subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            except OSError:
                pass

    def raise_player(self) -> None:
        self._call_player("Raise")

    def play_pause(self) -> None:
        self._call_player("PlayPause")

    def next_track(self) -> None:
        self._call_player("Next")

    def previous_track(self) -> None:
        self._call_player("Previous")

    def seek_fraction(self, fraction: float) -> None:
        state = self._last_state
        if not state.active or not state.can_seek or state.is_live or state.length_us <= 0:
            return
        target_us = min(state.length_us - 1, int(max(0.0, min(1.0, fraction)) * state.length_us))
        if state.track_id and state.track_id != "/org/mpris/MediaPlayer2/TrackList/NoTrack":
            self._call_player("SetPosition", state.track_id, target_us)
        else:
            self._call_player("Seek", target_us - state.position_us)


# ---------------------------------------------------------------------------
# Downloads Monitor (~/Downloads)
# ---------------------------------------------------------------------------

ACTIVE_DOWNLOAD_SUFFIXES = (".crdownload", ".part", ".download", ".tmp", ".opdownload", ".incomplete")


@dataclass
class DownloadStatus:
    active: bool = False
    filename: str = ""
    size_bytes: int = 0
    speed_mb_s: float = 0.0
    count: int = 0
    completed: int = 0


class DownloadMonitor:
    """Tracks active downloads in ~/Downloads and computes live MB/s."""

    def __init__(self, downloads_dir: Path | None = None) -> None:
        self._dir = downloads_dir or (Path.home() / "Downloads")
        self._prev_sizes: dict[str, tuple[int, float, int]] = {}

    def poll(self, *, rescan: bool = True) -> DownloadStatus:
        if not rescan and not self._prev_sizes:
            return DownloadStatus()

        now = time.monotonic()
        result = DownloadStatus()
        current_keys: set[str] = set()

        try:
            entries = list(self._dir.iterdir()) if rescan else map(Path, self._prev_sizes)
        except OSError:
            return DownloadStatus()

        for entry in entries:
            if not entry.is_file():
                continue
            name = entry.name
            is_partial = name.lower().endswith(ACTIVE_DOWNLOAD_SUFFIXES)
            try:
                st = entry.stat()
            except OSError:
                continue

            # Only inspect partial downloads or files modified in the last 10s
            if not is_partial and (time.time() - st.st_mtime) > 10.0:
                continue

            key = str(entry)
            current_keys.add(key)
            size = st.st_size
            speed_mb_s = 0.0

            if key in self._prev_sizes:
                prev_size, prev_t, _ = self._prev_sizes[key]
                dt = max(0.05, now - prev_t)
                delta = size - prev_size
                if delta > 0:
                    speed_mb_s = (delta / (1024 * 1024)) / dt

            self._prev_sizes[key] = (size, now, st.st_ino)

            if (is_partial and time.time() - st.st_mtime < 60) or speed_mb_s > 0:
                display_name = name
                for sfx in ACTIVE_DOWNLOAD_SUFFIXES:
                    if display_name.lower().endswith(sfx):
                        display_name = display_name[: -len(sfx)]
                        break
                result.active = True
                result.count += 1
                result.filename = display_name or name
                result.size_bytes += size
                result.speed_mb_s += speed_mb_s

        # A disappeared temporary file may have been cancelled. Only report a
        # rename to its expected final name on the same filesystem.
        for stale in set(self._prev_sizes) - current_keys:
            size, _, inode = self._prev_sizes.pop(stale)
            partial = Path(stale)
            if partial.suffix.lower() not in ACTIVE_DOWNLOAD_SUFFIXES or partial.exists():
                continue
            try:
                final = partial.with_suffix("").stat()
            except OSError:
                continue
            if inode and final.st_ino == inode and final.st_size >= max(1, size):
                result.completed += 1
        return result


# ---------------------------------------------------------------------------
# System HUD (Battery & PipeWire/PulseAudio Volume)
# ---------------------------------------------------------------------------

@dataclass
class SystemHUDState:
    battery_percent: int | None = None
    battery_charging: bool = False
    volume_percent: int | None = None
    muted: bool = False


class SystemHUDMonitor:
    """Reads Linux battery (/sys/class/power_supply) and PipeWire volume."""

    def __init__(self, power_supply_dir: Path | None = None) -> None:
        self._power_dir = power_supply_dir or Path("/sys/class/power_supply")
        self._has_brightnessctl = shutil.which("brightnessctl") is not None
        self._has_wpctl = shutil.which("wpctl") is not None
        self._has_pactl = shutil.which("pactl") is not None

    def read_battery(self) -> tuple[int | None, bool]:
        if not self._power_dir.exists():
            return None, False
        try:
            for item in sorted(self._power_dir.iterdir()):
                if not item.name.startswith("BAT"):
                    continue
                cap_file = item / "capacity"
                status_file = item / "status"
                if cap_file.exists():
                    pct = int(cap_file.read_text(encoding="utf-8").strip())
                    charging = False
                    if status_file.exists():
                        st = status_file.read_text(encoding="utf-8").strip().lower()
                        charging = st in ("charging", "full")
                    return max(0, min(100, pct)), charging
        except (OSError, ValueError):
            pass
        return None, False

    @staticmethod
    def read_brightness(folder: Path = Path("/sys/class/backlight")) -> int | None:
        for device in sorted(folder.glob("*")):
            try:
                maximum = int((device / "max_brightness").read_text())
                value = int((device / "brightness").read_text())
                if maximum > 0:
                    return round(100 * value / maximum)
            except (OSError, ValueError):
                continue
        return None

    def adjustment(self, brightness: bool, delta: float) -> list[str]:
        if brightness:
            if self._has_brightnessctl:
                step = max(1, round(abs(delta)))
                return ["brightnessctl", "-c", "backlight", "set", f"+{step}%" if delta > 0 else f"{step}%-"]
        elif self._has_wpctl:
            return ["wpctl", "set-volume", "-l", "1.0", "@DEFAULT_AUDIO_SINK@",
                    f"{abs(delta):.2f}%{'+' if delta > 0 else '-'}"]
        elif self._has_pactl:
            volume, _ = self.read_volume()
            if volume is not None:
                return ["pactl", "set-sink-volume", "@DEFAULT_SINK@", f"{max(0, min(100, volume + delta)):.2f}%"]
        return []

    def read_volume(self) -> tuple[int | None, bool]:
        if self._has_wpctl:
            try:
                out = subprocess.check_output(
                    ["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"],
                    text=True,
                    timeout=0.5,
                    stderr=subprocess.DEVNULL,
                ).strip()
                # Example: "Volume: 0.65" or "Volume: 0.65 [MUTED]"
                m = re.search(r"([0-9]+\.[0-9]+)", out)
                if m:
                    pct = int(round(float(m.group(1)) * 100))
                    muted = "MUTED" in out.upper()
                    return pct, muted
            except Exception:
                pass

        if self._has_pactl:
            try:
                out = subprocess.check_output(
                    ["pactl", "get-sink-volume", "@DEFAULT_SINK@"],
                    text=True,
                    timeout=0.5,
                    stderr=subprocess.DEVNULL,
                )
                m = re.search(r"(\d+)%", out)
                if m:
                    return int(m.group(1)), False
            except Exception:
                pass
        return None, False

    def poll(self) -> SystemHUDState:
        batt_pct, charging = self.read_battery()
        vol_pct, muted = self.read_volume()
        return SystemHUDState(
            battery_percent=batt_pct,
            battery_charging=charging,
            volume_percent=vol_pct,
            muted=muted,
        )


def send_desktop_notification(title: str, body: str) -> None:
    if shutil.which("notify-send"):
        try:
            subprocess.Popen(
                ["notify-send", "-a", "NotchHub", title, body],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        except OSError:
            pass
