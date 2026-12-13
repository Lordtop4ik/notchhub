"""Tray tab: Drag-and-drop file shelf with multi-select and drag-out support."""

from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path

from PyQt6.QtCore import QMimeData, QPoint, Qt, QTimer, QUrl, pyqtSignal
from PyQt6.QtGui import QDrag, QKeySequence, QPixmap, QShortcut
from PyQt6.QtWidgets import (
    QApplication,
    QFileDialog,
    QFrame,
    QHBoxLayout,
    QLabel,
    QPushButton,
    QScrollArea,
    QVBoxLayout,
    QWidget,
)

from .localization import tr
from .managers import FileTrayManager, TrayFileItem


class _TrayTile(QFrame):
    """Individual draggable file tile inside the Tray shelf."""

    clicked = pyqtSignal(str, object)  # item_id, Qt.KeyboardModifier
    double_clicked = pyqtSignal(str)
    drag_requested = pyqtSignal(str, object)  # item_id, _TrayTile source widget

    def __init__(self, item: TrayFileItem, selected: bool, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self.item = item
        self._press_pos: QPoint | None = None
        self._did_drag = False
        self.setFixedSize(114, 100)
        self.setObjectName("trayTile")
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.set_selected(selected)

        lay = QVBoxLayout(self)
        lay.setContentsMargins(6, 6, 6, 6)
        lay.setSpacing(5)

        thumb = QLabel()
        thumb.setFixedSize(42, 42)
        thumb.setAlignment(Qt.AlignmentFlag.AlignCenter)
        thumb.setStyleSheet("background: transparent; border: none;")

        pm = QPixmap(item.path) if item.is_image else QPixmap()
        if not pm.isNull():
            thumb.setPixmap(pm.scaled(42, 42, Qt.AspectRatioMode.KeepAspectRatio,
                                      Qt.TransformationMode.SmoothTransformation))
        else:
            path = Path(item.path)
            ext = "DIR" if path.is_dir() else path.suffix[1:].upper() or "FILE"
            accent = {
                "PDF": "#ff9d98", "DIR": "#87caff", "MP3": "#d3abff",
                "WAV": "#d3abff", "ZIP": "#ffca80", "MP4": "#ffa6cb",
            }.get(ext, "#89e3cf")
            thumb.setTextFormat(Qt.TextFormat.PlainText)
            thumb.setText(ext[:4])
            thumb.setStyleSheet(
                f"background: {accent}; color: #141418; font-size: 11px;"
                "font-weight: 700; border: none; border-radius: 11px;"
            )

        name = QLabel()
        name.setTextFormat(Qt.TextFormat.PlainText)
        name.setAlignment(Qt.AlignmentFlag.AlignCenter)
        name.setToolTip(f"{item.name}\n{item.human_size}")
        name.setStyleSheet("color: #f2f2f7; font-size: 12px; border: none; background: transparent;")

        name.ensurePolished()
        name.setText(name.fontMetrics().elidedText(item.name, Qt.TextElideMode.ElideMiddle, 98))
        self.setToolTip(name.toolTip())

        size_lbl = QLabel(item.human_size)
        size_lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
        size_lbl.setStyleSheet("color: #b6b6bd; font-size: 11px; border: none; background: transparent;")

        for lbl in (thumb, name, size_lbl):
            lbl.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)

        lay.addWidget(thumb, 0, Qt.AlignmentFlag.AlignCenter)
        lay.addWidget(name)
        lay.addWidget(size_lbl)

    def set_selected(self, selected: bool) -> None:
        if selected:
            self.setStyleSheet(
                "QFrame#trayTile { background: rgba(0, 214, 188, 46); border: 1px solid #00bfa9; border-radius: 15px; }"
            )
        else:
            self.setStyleSheet(
                "QFrame#trayTile { background: #2a2a2d; border: 1px solid #38383c; border-radius: 15px; }"
                "QFrame#trayTile:hover { background: #39393f; }"
            )

    def mousePressEvent(self, event) -> None:  # noqa: N802
        if event.button() == Qt.MouseButton.LeftButton:
            self._press_pos = event.pos()
            self._did_drag = False
            event.accept()
            return
        super().mousePressEvent(event)

    def mouseMoveEvent(self, event) -> None:  # noqa: N802
        if (
            self._press_pos is not None
            and not self._did_drag
            and (event.buttons() & Qt.MouseButton.LeftButton)
            and (event.pos() - self._press_pos).manhattanLength() >= 6
        ):
            self._did_drag = True
            self._press_pos = None
            self.drag_requested.emit(self.item.id, self)
            event.accept()
            return
        super().mouseMoveEvent(event)

    def mouseReleaseEvent(self, event) -> None:  # noqa: N802
        if event.button() == Qt.MouseButton.LeftButton:
            was_drag = self._did_drag
            self._press_pos = None
            self._did_drag = False
            if not was_drag and self.rect().contains(event.pos()):
                self.clicked.emit(self.item.id, event.modifiers())
            event.accept()
            return
        super().mouseReleaseEvent(event)

    def mouseDoubleClickEvent(self, event) -> None:  # noqa: N802
        self._press_pos = None
        self._did_drag = True
        self.double_clicked.emit(self.item.id)
        event.accept()


class TrayTabWidget(QWidget):
    """Drag-and-drop file shelf tab."""

    files_added = pyqtSignal()
    files_changed = pyqtSignal(int)
    drag_out_changed = pyqtSignal(bool)

    def __init__(self, manager: FileTrayManager, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self._language = "en"
        self._manager = manager
        self._selected: set[str] = set()
        self._anchor = self._focus = None
        self._tiles = {}
        self._dragging_out = False
        self.setAcceptDrops(True)

        root = QVBoxLayout(self)
        root.setContentsMargins(0, 4, 0, 4)
        root.setSpacing(6)

        # Action bar
        bar = QHBoxLayout()
        bar.setSpacing(6)
        self._count_lbl = QLabel("Drop files here or drag them out")
        self._count_lbl.setStyleSheet("color: #dadade; font-size: 13px; font-weight: 600;")
        bar.addWidget(self._count_lbl)
        bar.addStretch(1)

        add_btn = self._small_btn("+ Add Files")
        add_btn.clicked.connect(self._browse_files)
        copy_btn = self._small_btn("Copy")
        copy_btn.clicked.connect(self._copy_selected)
        open_btn = self._small_btn("Open")
        open_btn.clicked.connect(self._open_selected)
        rm_btn = self._small_btn("Remove")
        rm_btn.clicked.connect(self._remove_selected)
        clear_btn = self._small_btn("Clear")
        clear_btn.clicked.connect(self._clear_all)
        self._add_btn = add_btn
        self._selection_actions = (open_btn, rm_btn)
        self._file_actions = (copy_btn, clear_btn)
        add_btn.setObjectName("addFiles")
        for b in (add_btn, copy_btn, open_btn, rm_btn, clear_btn):
            bar.addWidget(b)
        self._titles = [(btn, btn.text()) for btn in (add_btn, copy_btn, open_btn, rm_btn, clear_btn)]
        root.addLayout(bar)

        # Dashed drop area + horizontal tile strip
        self._drop_frame = QFrame()
        self._drop_frame.setObjectName("dropFrame")
        self._drop_frame.setFixedHeight(130)
        self._drop_frame.setStyleSheet(
            "QFrame#dropFrame { background: rgba(255,255,255,10); border: 1px dashed #525257; border-radius: 19px; }"
        )
        drop_lay = QVBoxLayout(self._drop_frame)
        drop_lay.setContentsMargins(8, 6, 8, 6)

        self._scroll = QScrollArea()
        self._scroll.setWidgetResizable(True)
        self._scroll.viewport().setStyleSheet("background: transparent;")
        self._scroll.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self._scroll.setFrameShape(QFrame.Shape.NoFrame)
        self._scroll.setStyleSheet(
            "QScrollArea { background: transparent; border: none; }"
            "QScrollBar:horizontal { height: 6px; background: transparent; }"
            "QScrollBar::handle:horizontal { background: #525258; border-radius: 3px; min-width: 24px; }"
            "QScrollBar::add-line:horizontal, QScrollBar::sub-line:horizontal { width: 0; }"
            "QScrollBar::add-page:horizontal, QScrollBar::sub-page:horizontal { background: transparent; }"
        )

        self._tiles_host = QWidget()
        self._tiles_host.setStyleSheet("background: transparent;")
        self._tiles_lay = QHBoxLayout(self._tiles_host)
        self._tiles_lay.setContentsMargins(2, 2, 2, 2)
        self._tiles_lay.setSpacing(8)
        self._scroll.setWidget(self._tiles_host)
        self._scroll.horizontalScrollBar().rangeChanged.connect(self._sync_scroll)
        drop_lay.addWidget(self._scroll)
        root.addWidget(self._drop_frame)

        # Keyboard shortcuts (Ctrl+A, Ctrl+C, Delete)
        QShortcut(QKeySequence("Ctrl+A"), self, activated=self._select_all)
        QShortcut(QKeySequence("Ctrl+C"), self, activated=self._copy_selected)
        QShortcut(QKeySequence(Qt.Key.Key_Delete), self, activated=self._remove_selected)
        QShortcut(QKeySequence(Qt.Key.Key_Backspace), self, activated=self._remove_selected)

        for key in ("Left", "Right", "Shift+Left", "Shift+Right"):
            QShortcut(QKeySequence(key), self, activated=lambda k=key: self._move(k))
        QShortcut(QKeySequence("Escape"), self, activated=self._deselect)
        QShortcut(QKeySequence("Ctrl+V"), self, activated=self._paste)
        self.refresh()

    def resizeEvent(self, event) -> None:  # noqa: N802
        compact = event.size().width() < 520
        self._count_lbl.setVisible(not compact)
        self._add_btn.setText(tr("+ Add" if compact else "+ Add Files", self._language))
        super().resizeEvent(event)

    @staticmethod
    def _small_btn(label: str) -> QPushButton:
        b = QPushButton(label)
        b.setCursor(Qt.CursorShape.PointingHandCursor)
        b.setStyleSheet(
            "QPushButton { background: #2c2c30; color: #f2f2f7; border: none; border-radius: 13px; "
            "padding: 6px 8px; font-size: 12px; font-weight: 500; }"
            "QPushButton:hover { background: #434349; }"
            "QPushButton#addFiles { background: #83e3cf; color: #112721; font-weight: 600; }"
            "QPushButton#addFiles:hover { background: #a4f5e4; }"
            "QPushButton:disabled { background: #212124; color: #898990; }"
        )
        return b

    def add_paths(self, paths: list[str]) -> None:
        if self._manager.add_paths(paths):
            self.files_added.emit()
            self._deselect()
            self.refresh()
            QTimer.singleShot(0, self._reveal_last)

    def _paste(self):
        mime = QApplication.clipboard().mimeData()
        if mime:
            self.add_paths([u.toLocalFile() for u in mime.urls() if u.isLocalFile()])

    def _sync_scroll(self, minimum, maximum):
        if self._focus in self._tiles:
            self._scroll.ensureWidgetVisible(self._tiles[self._focus], 4, 0)
        else:
            self._reveal_last()

    def _reveal_last(self):
        bar = self._scroll.horizontalScrollBar()
        bar.setValue(bar.maximum())

    def showEvent(self, event):
        super().showEvent(event)
        missing = set()
        for item in self._manager.items:
            try:
                Path(item.path).lstat()
            except FileNotFoundError:
                missing.add(item.id)
            except OSError:
                continue
        if missing:
            self._manager.remove_ids(missing)
            self.refresh()
        if not self._focus:
            QTimer.singleShot(0, self._reveal_last)

    def set_language(self, language):
        if language != self._language:
            self._language = language
            for btn, text in self._titles:
                btn.setText(tr(text, language))
            self.refresh()

    def refresh(self) -> None:
        while self._tiles_lay.count():
            w = self._tiles_lay.takeAt(0)
            if w.widget():
                w.widget().deleteLater()

        valid_ids = {i.id for i in self._manager.items}
        self._selected &= valid_ids
        self._tiles.clear()
        if self._focus not in valid_ids or self._anchor not in valid_ids:
            self._focus = self._anchor = next(iter(self._selected), None)

        if not self._manager.items:
            placeholder = QLabel(tr("Drop files here or paste with Ctrl+V", self._language))
            placeholder.setAlignment(Qt.AlignmentFlag.AlignCenter)
            placeholder.setStyleSheet("color: #b7b7bf; font-size: 14px; border: none;")
            self._tiles_lay.addWidget(placeholder, 1)
            self._count_lbl.setText(tr("Tray is empty", self._language))
        else:
            for item in self._manager.items:
                tile = _TrayTile(item, item.id in self._selected)
                self._tiles[item.id] = tile
                tile.clicked.connect(self._on_tile_clicked)
                tile.double_clicked.connect(self._on_tile_double_clicked)
                tile.drag_requested.connect(self._start_drag)
                self._tiles_lay.addWidget(tile)
            self._tiles_lay.addStretch(1)
        self._update_selection()
        self.files_changed.emit(len(self._manager.items))

    def _update_selection(self):
        for key, tile in self._tiles.items():
            tile.set_selected(key in self._selected)
        n = len(self._tiles)
        count = len(self._selected)
        for button in self._selection_actions:
            button.setEnabled(bool(count))
        for button in self._file_actions:
            button.setEnabled(bool(n))
        if n and self._language == "ru":
            self._count_lbl.setText(f"Файлов {n}" + (f" · выбрано {count}" if count else ""))
        elif n:
            self._count_lbl.setText(f"{n} file{'s' if n != 1 else ''}" + (f" · {count} selected" if count else ""))
        if self._focus in self._tiles:
            self._scroll.ensureWidgetVisible(self._tiles[self._focus], 4, 0)

    def _deselect(self):
        self._selected.clear()
        self._focus = self._anchor = None
        self._update_selection()

    def _move(self, key):
        ids = list(self._tiles)
        if not ids:
            return
        step = 1 if key.endswith("Right") else -1
        index = ids.index(self._focus) if self._focus in ids else (-1 if step > 0 else len(ids))
        target = ids[max(0, min(len(ids) - 1, index + step))]
        self._select(target, key.startswith("Shift"), False)

    def _select(self, item_id, extend, toggle):
        ids = list(self._tiles)
        if extend and self._anchor in ids:
            a, b = sorted((ids.index(self._anchor), ids.index(item_id)))
            selected = set(ids[a:b + 1])
            self._selected = self._selected | selected if toggle else selected
        else:
            if toggle:
                self._selected.symmetric_difference_update({item_id})
            else:
                self._selected = {item_id}
            if item_id not in self._selected:
                item_id = next((i for i in ids if i in self._selected), None)
            self._anchor = item_id
        self._focus = item_id
        self._update_selection()

    def _on_tile_clicked(self, item_id: str, modifiers) -> None:
        shift = bool(modifiers & Qt.KeyboardModifier.ShiftModifier)
        ctrl = bool(modifiers & Qt.KeyboardModifier.ControlModifier)
        if not shift and not ctrl and self._selected == {item_id}:
            self._deselect()
        else:
            self._select(item_id, shift, ctrl)

    def _on_tile_double_clicked(self, item_id: str) -> None:
        item = next((i for i in self._manager.items if i.id == item_id), None)
        if item and shutil.which("xdg-open"):
            subprocess.Popen(
                ["xdg-open", item.path],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )

    @staticmethod
    def _build_file_mime(urls: list[QUrl]) -> QMimeData:
        mime = QMimeData()
        mime.setUrls(urls)
        encoded = [bytes(u.toEncoded()).decode("ascii") for u in urls]
        gnome_payload = "copy\n" + "\n".join(encoded)
        mime.setData("x-special/gnome-copied-files", gnome_payload.encode("utf-8"))
        return mime

    def _copy_selected(self) -> None:
        target_ids = self._selected if self._selected else {i.id for i in self._manager.items}
        urls = [
            QUrl.fromLocalFile(i.path)
            for i in self._manager.items
            if i.id in target_ids and Path(i.path).exists()
        ]
        if not urls:
            return
        cb = QApplication.clipboard()
        if cb is not None:
            cb.setMimeData(self._build_file_mime(urls))
            if self._language == "ru":
                self._count_lbl.setText(f"Скопировано файлов: {len(urls)}")
            else:
                self._count_lbl.setText(f"Copied {len(urls)} file{'s' if len(urls) != 1 else ''} to clipboard")

    def _start_drag(self, dragged_id: str, source_widget: QWidget | None = None) -> None:
        target_ids = self._selected if dragged_id in self._selected else {dragged_id}
        items = [
            i for i in self._manager.items
            if i.id in target_ids and Path(i.path).exists()
        ]
        urls = [QUrl.fromLocalFile(i.path) for i in items]
        if not urls:
            return

        drag_source = source_widget if source_widget is not None else self
        mime = self._build_file_mime(urls)
        drag = QDrag(drag_source)
        drag.setMimeData(mime)

        if items[0].is_image:
            pm = QPixmap(items[0].path)
            if not pm.isNull():
                drag.setPixmap(
                    pm.scaled(
                        56,
                        56,
                        Qt.AspectRatioMode.KeepAspectRatio,
                        Qt.TransformationMode.SmoothTransformation,
                    )
                )
        elif source_widget is not None:
            snap = source_widget.grab()
            if not snap.isNull():
                drag.setPixmap(snap)
                drag.setHotSpot(QPoint(snap.width() // 2, snap.height() // 2))

        if os.environ.get("NOTCHHUB_DEBUG"):
            print(f"[NotchHub Tray] start_drag count={len(urls)} paths={[i.path for i in items]}", flush=True)

        self._dragging_out = True
        self.drag_out_changed.emit(True)
        try:
            res = drag.exec(Qt.DropAction.CopyAction)
            if os.environ.get("NOTCHHUB_DEBUG"):
                print(f"[NotchHub Tray] end_drag result={res}", flush=True)
        finally:
            self._dragging_out = False
            self.drag_out_changed.emit(False)

    def _select_all(self) -> None:
        self._selected = {i.id for i in self._manager.items}
        self._update_selection()

    def _browse_files(self) -> None:
        paths, _ = QFileDialog.getOpenFileNames(self, "Add Files to NotchHub Tray")
        if paths:
            self.add_paths(paths)

    def _open_selected(self) -> None:
        if not self._selected:
            return
        for item in self._manager.items:
            if item.id in self._selected and shutil.which("xdg-open"):
                subprocess.Popen(
                    ["xdg-open", item.path],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )

    def _remove_selected(self) -> None:
        if not self._selected:
            return
        self._manager.remove_ids(set(self._selected))
        self._selected.clear()
        self.refresh()

    def _clear_all(self) -> None:
        self._manager.clear_all()
        self._selected.clear()
        self.refresh()

    # Drag & Drop into Tray
    def dragEnterEvent(self, event) -> None:  # noqa: N802
        if self._dragging_out:
            event.ignore()
            return
        if event.possibleActions() & Qt.DropAction.CopyAction and any(u.isLocalFile() for u in event.mimeData().urls()):
            event.setDropAction(Qt.DropAction.CopyAction)
            event.accept()

    def dropEvent(self, event) -> None:  # noqa: N802
        if self._dragging_out:
            event.ignore()
            return
        paths = [u.toLocalFile() for u in event.mimeData().urls() if u.isLocalFile()]
        if paths:
            self.add_paths(paths)
            event.setDropAction(Qt.DropAction.CopyAction)
            event.accept()
