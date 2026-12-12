"""Tray tab: Drag-and-drop file shelf with multi-select and drag-out support."""

from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path

from PyQt6.QtCore import QMimeData, QPoint, Qt, QUrl, pyqtSignal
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
        self.setFixedSize(96, 108)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.set_selected(selected)

        lay = QVBoxLayout(self)
        lay.setContentsMargins(6, 6, 6, 6)
        lay.setSpacing(4)

        thumb = QLabel()
        thumb.setFixedSize(54, 54)
        thumb.setAlignment(Qt.AlignmentFlag.AlignCenter)
        thumb.setStyleSheet("background: transparent; border: none;")

        if item.is_image:
            pm = QPixmap(item.path)
            if not pm.isNull():
                thumb.setPixmap(
                    pm.scaled(
                        54,
                        54,
                        Qt.AspectRatioMode.KeepAspectRatio,
                        Qt.TransformationMode.SmoothTransformation,
                    )
                )
            else:
                thumb.setText("🖼")
                thumb.setStyleSheet("font-size: 26px; color: #f2f2f7; border: none;")
        else:
            p = Path(item.path)
            icon = "📁" if p.is_dir() else "📄"
            thumb.setText(icon)
            thumb.setStyleSheet("font-size: 26px; color: #f2f2f7; border: none;")

        name = QLabel(item.name if len(item.name) <= 13 else item.name[:12] + "…")
        name.setAlignment(Qt.AlignmentFlag.AlignCenter)
        name.setToolTip(f"{item.name}\n{item.human_size}")
        name.setStyleSheet("color: #f2f2f7; font-size: 10px; border: none; background: transparent;")

        size_lbl = QLabel(item.human_size)
        size_lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
        size_lbl.setStyleSheet("color: #8e8e93; font-size: 9px; border: none; background: transparent;")

        for lbl in (thumb, name, size_lbl):
            lbl.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents, True)

        lay.addWidget(thumb, 0, Qt.AlignmentFlag.AlignCenter)
        lay.addWidget(name)
        lay.addWidget(size_lbl)

    def set_selected(self, selected: bool) -> None:
        if selected:
            self.setStyleSheet(
                "QFrame { background: #0a84ff44; border: 1.5px solid #0a84ff; border-radius: 10px; }"
            )
        else:
            self.setStyleSheet(
                "QFrame { background: #121216; border: 1px solid #222228; border-radius: 10px; }"
                "QFrame:hover { background: #1c1c22; }"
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

    files_changed = pyqtSignal(int)
    drag_out_changed = pyqtSignal(bool)

    def __init__(self, manager: FileTrayManager, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self._manager = manager
        self._selected: set[str] = set()
        self._dragging_out = False
        self.setAcceptDrops(True)

        root = QVBoxLayout(self)
        root.setContentsMargins(6, 4, 6, 4)
        root.setSpacing(6)

        # Action bar
        bar = QHBoxLayout()
        bar.setSpacing(6)
        self._count_lbl = QLabel("Drop files here or drag them out")
        self._count_lbl.setStyleSheet("color: #8e8e93; font-size: 11px;")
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
        for b in (add_btn, copy_btn, open_btn, rm_btn, clear_btn):
            bar.addWidget(b)
        root.addLayout(bar)

        # Dashed drop area + horizontal tile strip
        self._drop_frame = QFrame()
        self._drop_frame.setFixedHeight(130)
        self._drop_frame.setStyleSheet(
            "QFrame { background: #09090b; border: 1.5px dashed #2e2e36; border-radius: 14px; }"
        )
        drop_lay = QVBoxLayout(self._drop_frame)
        drop_lay.setContentsMargins(8, 6, 8, 6)

        self._scroll = QScrollArea()
        self._scroll.setWidgetResizable(True)
        self._scroll.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self._scroll.setFrameShape(QFrame.Shape.NoFrame)
        self._scroll.setStyleSheet("background: transparent; border: none;")

        self._tiles_host = QWidget()
        self._tiles_host.setStyleSheet("background: transparent;")
        self._tiles_lay = QHBoxLayout(self._tiles_host)
        self._tiles_lay.setContentsMargins(2, 2, 2, 2)
        self._tiles_lay.setSpacing(8)
        self._scroll.setWidget(self._tiles_host)
        drop_lay.addWidget(self._scroll)
        root.addWidget(self._drop_frame)

        # Keyboard shortcuts (Ctrl+A, Ctrl+C, Delete)
        QShortcut(QKeySequence("Ctrl+A"), self, activated=self._select_all)
        QShortcut(QKeySequence("Ctrl+C"), self, activated=self._copy_selected)
        QShortcut(QKeySequence(Qt.Key.Key_Delete), self, activated=self._remove_selected)
        QShortcut(QKeySequence(Qt.Key.Key_Backspace), self, activated=self._remove_selected)

        self.refresh()

    @staticmethod
    def _small_btn(label: str) -> QPushButton:
        b = QPushButton(label)
        b.setCursor(Qt.CursorShape.PointingHandCursor)
        b.setStyleSheet(
            "QPushButton { background: #18181c; color: #e5e5ea; border: none; border-radius: 6px; "
            "padding: 3px 8px; font-size: 10px; }"
            "QPushButton:hover { background: #2c2c34; }"
        )
        return b

    def add_paths(self, paths: list[str]) -> None:
        if self._manager.add_paths(paths):
            self.refresh()

    def refresh(self) -> None:
        while self._tiles_lay.count():
            w = self._tiles_lay.takeAt(0)
            if w.widget():
                w.widget().deleteLater()

        valid_ids = {i.id for i in self._manager.items}
        self._selected &= valid_ids

        if not self._manager.items:
            placeholder = QLabel("Drag & drop files onto the notch to store them temporarily")
            placeholder.setAlignment(Qt.AlignmentFlag.AlignCenter)
            placeholder.setStyleSheet("color: #66666e; font-size: 12px; border: none;")
            self._tiles_lay.addWidget(placeholder, 1)
            self._count_lbl.setText("Tray is empty")
        else:
            for item in self._manager.items:
                tile = _TrayTile(item, item.id in self._selected)
                tile.clicked.connect(self._on_tile_clicked)
                tile.double_clicked.connect(self._on_tile_double_clicked)
                tile.drag_requested.connect(self._start_drag)
                self._tiles_lay.addWidget(tile)
            self._tiles_lay.addStretch(1)
            n = len(self._manager.items)
            sel = len(self._selected)
            self._count_lbl.setText(
                f"{n} file{'s' if n != 1 else ''}" + (f" · {sel} selected" if sel else "")
            )
        self.files_changed.emit(len(self._manager.items))

    def _on_tile_clicked(self, item_id: str, modifiers) -> None:
        if modifiers & Qt.KeyboardModifier.ControlModifier:
            if item_id in self._selected:
                self._selected.remove(item_id)
            else:
                self._selected.add(item_id)
        else:
            if self._selected == {item_id}:
                self._selected.clear()
            else:
                self._selected = {item_id}
        self.refresh()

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
        target_ids = self._selected if self._selected else {i.id for i in self._manager.items[:1]}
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
        self.refresh()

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
        if event.mimeData().hasUrls():
            event.acceptProposedAction()

    def dropEvent(self, event) -> None:  # noqa: N802
        if self._dragging_out:
            event.ignore()
            return
        paths = [u.toLocalFile() for u in event.mimeData().urls() if u.isLocalFile()]
        if paths:
            self.add_paths(paths)
            event.acceptProposedAction()
