"""Persistent managers for Quick Notes, Tasks, Timer, and File Tray."""

from __future__ import annotations

import json
import shutil
import time
import uuid
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Callable

from .settings_store import xdg_config_dir, xdg_data_dir


# ---------------------------------------------------------------------------
# Quick Notes
# ---------------------------------------------------------------------------

NOTE_COLORS = ["#f5c542", "#5ac8fa", "#ff6b6b", "#51cf66", "#cc88ff"]


@dataclass
class NoteItem:
    id: str
    text: str
    color: str = "#f5c542"
    updated_at: float = 0.0


class NotesManager:
    def __init__(self, config_dir: Path | None = None) -> None:
        self._dir = config_dir or xdg_config_dir()
        self._dir.mkdir(parents=True, exist_ok=True)
        self._path = self._dir / "notes.json"
        self.notes: list[NoteItem] = self._load()
        if not self.notes:
            self.notes.append(
                NoteItem(
                    id=str(uuid.uuid4()),
                    text="",
                    color=NOTE_COLORS[0],
                    updated_at=time.time(),
                )
            )

    def _load(self) -> list[NoteItem]:
        if not self._path.exists():
            return []
        try:
            data = json.loads(self._path.read_text(encoding="utf-8"))
            if isinstance(data, list):
                return [
                    NoteItem(
                        id=str(item.get("id", uuid.uuid4())),
                        text=str(item.get("text", "")),
                        color=str(item.get("color", NOTE_COLORS[0])),
                        updated_at=float(item.get("updated_at", 0.0)),
                    )
                    for item in data
                    if isinstance(item, dict)
                ]
        except (OSError, json.JSONDecodeError, ValueError):
            pass
        return []

    def save(self) -> None:
        tmp = self._path.with_suffix(".tmp")
        tmp.write_text(
            json.dumps([asdict(n) for n in self.notes], indent=2, ensure_ascii=False),
            encoding="utf-8",
        )
        tmp.replace(self._path)

    def add_note(self, color: str | None = None) -> NoteItem:
        chosen = color or NOTE_COLORS[len(self.notes) % len(NOTE_COLORS)]
        item = NoteItem(
            id=str(uuid.uuid4()),
            text="",
            color=chosen,
            updated_at=time.time(),
        )
        self.notes.insert(0, item)
        self.save()
        return item

    def update_note(self, note_id: str, text: str) -> None:
        for note in self.notes:
            if note.id == note_id:
                note.text = text
                note.updated_at = time.time()
                self.save()
                return

    def set_color(self, note_id: str, color: str) -> None:
        for note in self.notes:
            if note.id == note_id:
                note.color = color
                self.save()
                return

    def delete_note(self, note_id: str) -> None:
        self.notes = [n for n in self.notes if n.id != note_id]
        if not self.notes:
            self.notes.append(
                NoteItem(
                    id=str(uuid.uuid4()),
                    text="",
                    color=NOTE_COLORS[0],
                    updated_at=time.time(),
                )
            )
        self.save()


# ---------------------------------------------------------------------------
# Tasks (Quick To-Do)
# ---------------------------------------------------------------------------

@dataclass
class TaskItem:
    id: str
    title: str
    done: bool = False


class TasksManager:
    def __init__(self, config_dir: Path | None = None) -> None:
        self._dir = config_dir or xdg_config_dir()
        self._dir.mkdir(parents=True, exist_ok=True)
        self._path = self._dir / "tasks.json"
        self.tasks: list[TaskItem] = self._load()

    def _load(self) -> list[TaskItem]:
        if not self._path.exists():
            return []
        try:
            data = json.loads(self._path.read_text(encoding="utf-8"))
            if isinstance(data, list):
                return [
                    TaskItem(
                        id=str(t.get("id", uuid.uuid4())),
                        title=str(t.get("title", "")),
                        done=bool(t.get("done", False)),
                    )
                    for t in data
                    if isinstance(t, dict) and str(t.get("title", "")).strip()
                ]
        except (OSError, json.JSONDecodeError):
            pass
        return []

    def save(self) -> None:
        tmp = self._path.with_suffix(".tmp")
        tmp.write_text(
            json.dumps([asdict(t) for t in self.tasks], indent=2, ensure_ascii=False),
            encoding="utf-8",
        )
        tmp.replace(self._path)

    def add_task(self, title: str) -> TaskItem | None:
        clean = title.strip()
        if not clean:
            return None
        item = TaskItem(id=str(uuid.uuid4()), title=clean, done=False)
        self.tasks.insert(0, item)
        self.save()
        return item

    def toggle_task(self, task_id: str) -> None:
        for t in self.tasks:
            if t.id == task_id:
                t.done = not t.done
                self.save()
                return

    def delete_task(self, task_id: str) -> None:
        self.tasks = [t for t in self.tasks if t.id != task_id]
        self.save()


# ---------------------------------------------------------------------------
# Countdown Timer
# ---------------------------------------------------------------------------

class TimerManager:
    def __init__(self, on_finished: Callable[[], None] | None = None) -> None:
        self.total_seconds: int = 300  # default 5m
        self.remaining_seconds: int = 300
        self.running: bool = False
        self._on_finished = on_finished

    def set_duration(self, seconds: int) -> None:
        clamped = max(10, min(seconds, 35999))
        self.total_seconds = clamped
        self.remaining_seconds = clamped
        self.running = False

    def adjust_seconds(self, delta: int) -> None:
        if self.running:
            return
        self.set_duration(self.remaining_seconds + delta)

    def toggle(self) -> None:
        if self.remaining_seconds <= 0:
            self.remaining_seconds = self.total_seconds
        self.running = not self.running

    def reset(self) -> None:
        self.running = False
        self.remaining_seconds = self.total_seconds

    def tick(self) -> bool:
        """Advance timer by 1 second. Returns True if timer just finished."""
        if not self.running:
            return False
        if self.remaining_seconds > 0:
            self.remaining_seconds -= 1
        if self.remaining_seconds <= 0:
            self.running = False
            if self._on_finished:
                self._on_finished()
            return True
        return False

    @property
    def formatted(self) -> str:
        secs = max(0, self.remaining_seconds)
        h, rem = divmod(secs, 3600)
        m, s = divmod(rem, 60)
        if h > 0:
            return f"{h:02d}:{m:02d}:{s:02d}"
        return f"{m:02d}:{s:02d}"


# ---------------------------------------------------------------------------
# File Tray (Drag & Drop Shelf)
# ---------------------------------------------------------------------------

@dataclass
class TrayFileItem:
    id: str
    name: str
    path: str
    size_bytes: int
    added_at: float
    source: str = ""

    @property
    def is_image(self) -> bool:
        return Path(self.name).suffix.lower() in {
            ".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp"
        }

    @property
    def human_size(self) -> str:
        size = float(self.size_bytes)
        for unit in ("B", "KB", "MB", "GB"):
            if size < 1024 or unit == "GB":
                return f"{size:.0f} {unit}" if unit == "B" else f"{size:.1f} {unit}"
            size /= 1024
        return f"{self.size_bytes} B"


class FileTrayManager:
    def __init__(self, data_dir: Path | None = None) -> None:
        base = data_dir or xdg_data_dir()
        self.storage_dir = base / "tray_files"
        self.storage_dir.mkdir(parents=True, exist_ok=True)
        self._index_path = base / "tray_index.json"
        self.items: list[TrayFileItem] = self._load()

    def _load(self) -> list[TrayFileItem]:
        items: list[TrayFileItem] = []
        if self._index_path.exists():
            try:
                raw = json.loads(self._index_path.read_text(encoding="utf-8"))
                if isinstance(raw, list):
                    for entry in raw:
                        if not isinstance(entry, dict):
                            continue
                        if not entry.get("path"):
                            continue
                        p = Path(str(entry["path"]))
                        if p.exists():
                            items.append(
                                TrayFileItem(
                                    id=str(entry.get("id", uuid.uuid4())),
                                    name=str(entry.get("name", p.name)),
                                    path=str(p),
                                    size_bytes=self._calc_size(p),
                                    added_at=float(entry.get("added_at", time.time())),
                                    source=str(entry.get("source", "")),
                                )
                            )
            except (OSError, json.JSONDecodeError, ValueError):
                pass
        return sorted(items, key=lambda item: item.added_at)

    def _save(self) -> None:
        tmp = self._index_path.with_suffix(".tmp")
        tmp.write_text(
            json.dumps([asdict(i) for i in self.items], indent=2, ensure_ascii=False),
            encoding="utf-8",
        )
        tmp.replace(self._index_path)

    @staticmethod
    def _calc_size(path: Path) -> int:
        if path.is_file():
            try:
                return path.stat().st_size
            except OSError:
                return 0
        if path.is_dir():
            total = 0
            for child in path.rglob("*"):
                if child.is_file():
                    try:
                        total += child.stat().st_size
                    except OSError:
                        pass
            return total
        return 0

    def add_paths(self, source_paths: list[str | Path]) -> list[TrayFileItem]:
        added: list[TrayFileItem] = []
        for raw in source_paths:
            src = Path(raw).expanduser()
            if not src.exists():
                continue
            try:
                source = src.resolve()
                storage = self.storage_dir.resolve()
            except (OSError, RuntimeError):
                continue
            if source == storage or source in storage.parents:
                continue  # Never copy a directory into itself.
            existing = next((i for i in reversed(self.items)
                             if i.path == str(source) or i.source == str(source)), None)
            if existing and Path(existing.path).exists():
                copy = Path(existing.path)
                try:
                    original_stat, copy_stat = src.stat(), copy.stat()
                except OSError:
                    continue
                if copy == source or (
                    src.is_file() and copy.is_file()
                    and original_stat.st_mtime_ns == copy_stat.st_mtime_ns
                    and original_stat.st_size == copy_stat.st_size
                ):
                    self.items.remove(existing)
                    existing.added_at = time.time()
                    self.items.append(existing)
                    added.append(existing)
                    continue
            if storage in source.parents:
                continue

            item_id = str(uuid.uuid4())[:8]
            dest_dir = self.storage_dir / item_id
            dest = dest_dir / src.name
            try:
                dest_dir.mkdir(parents=True)
            except OSError:
                continue
            try:
                if src.is_dir():
                    shutil.copytree(src, dest, symlinks=True)
                else:
                    shutil.copy2(src, dest)
            except OSError:
                shutil.rmtree(dest_dir, ignore_errors=True)
                continue

            item = TrayFileItem(
                id=item_id,
                name=src.name,
                path=str(dest),
                size_bytes=self._calc_size(dest),
                added_at=time.time(),
                source=str(source),
            )
            self.items.append(item)
            added.append(item)

        if added:
            self._save()
        return added

    def remove_ids(self, item_ids: set[str]) -> None:
        remaining: list[TrayFileItem] = []
        for item in self.items:
            if item.id in item_ids:
                p = Path(item.path)
                # Remove its per-item container directory if inside storage_dir
                try:
                    parent = p.parent
                    if parent.name == item.id and parent.resolve().parent == self.storage_dir.resolve():
                        shutil.rmtree(parent, ignore_errors=True)
                except (OSError, RuntimeError):
                    pass
            else:
                remaining.append(item)
        self.items = remaining
        self._save()

    def clear_all(self) -> None:
        self.remove_ids({i.id for i in self.items})
