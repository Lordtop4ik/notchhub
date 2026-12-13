"""Mirror tab: horizontal-flipped live webcam preview (activates only when open)."""

from __future__ import annotations

from PyQt6.QtCore import Qt
from PyQt6.QtGui import QImage, QPainter, QPainterPath, QPixmap
from PyQt6.QtWidgets import QLabel, QVBoxLayout, QWidget


class MirrorTabWidget(QWidget):
    """Circular horizontal-flipped webcam preview."""

    def __init__(self, parent: QWidget | None = None) -> None:
        super().__init__(parent)
        self._camera = None
        self._session = None
        self._sink = None
        self._running = False

        lay = QVBoxLayout(self)
        lay.setContentsMargins(8, 8, 8, 8)
        lay.setAlignment(Qt.AlignmentFlag.AlignCenter)

        self._preview = QLabel("Camera Off")
        self._preview.setFixedSize(148, 148)
        self._preview.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self._preview.setWordWrap(True)
        self._preview.setStyleSheet(
            "background: #121216; color: #8e8e93; border: 1px solid #26262e; "
            "border-radius: 74px; font-size: 11px; padding: 12px;"
        )
        lay.addWidget(self._preview, 0, Qt.AlignmentFlag.AlignCenter)

    def showEvent(self, event):
        super().showEvent(event)
        self.start_camera()

    def hideEvent(self, event):
        self.stop_camera()
        super().hideEvent(event)

    def start_camera(self) -> None:
        if self._running:
            return
        try:
            from PyQt6.QtMultimedia import QCamera, QMediaCaptureSession, QMediaDevices, QVideoSink
        except (ImportError, OSError):
            self._preview.setText(
                "Install python3-pyqt6.qtmultimedia\nfor Mirror webcam"
            )
            return
        cameras = QMediaDevices.videoInputs()
        if not cameras:
            self._preview.setText("No webcam detected")
            return
        try:
            self._camera = QCamera(cameras[0])
            self._sink = QVideoSink(self)
            self._sink.videoFrameChanged.connect(self._on_frame)
            self._session = QMediaCaptureSession(self)
            self._session.setCamera(self._camera)
            self._session.setVideoSink(self._sink)
            self._camera.start()
            self._running = True
            self._preview.setText("Starting camera…")
        except Exception as exc:
            for obj in (self._session, self._sink, self._camera):
                if obj is not None:
                    obj.deleteLater()
            self._camera = self._session = self._sink = None
            self._preview.setText(f"Camera unavailable\n{exc}")

    def stop_camera(self) -> None:
        if not self._running:
            return
        try:
            if self._camera is not None:
                self._camera.stop()
        except Exception:
            pass
        self._session.deleteLater()
        self._sink.deleteLater()
        self._camera.deleteLater()
        self._camera = self._session = self._sink = None
        self._running = False
        self._preview.setPixmap(QPixmap())
        self._preview.setText("Camera Off")

    def _on_frame(self, frame) -> None:
        if not self._running or not frame.isValid():
            return
        img: QImage = frame.toImage()
        if img.isNull():
            return
        # Mirror horizontally
        mirrored = img.mirrored(True, False)
        size = 148
        scaled = QPixmap.fromImage(mirrored).scaled(
            size,
            size,
            Qt.AspectRatioMode.KeepAspectRatioByExpanding,
            Qt.TransformationMode.SmoothTransformation,
        )
        # Center crop & circular mask
        x = (scaled.width() - size) // 2
        y = (scaled.height() - size) // 2
        cropped = scaled.copy(x, y, size, size)

        out = QPixmap(size, size)
        out.fill(Qt.GlobalColor.transparent)
        p = QPainter(out)
        p.setRenderHint(QPainter.RenderHint.Antialiasing)
        path = QPainterPath()
        path.addEllipse(0, 0, size, size)
        p.setClipPath(path)
        p.drawPixmap(0, 0, cropped)
        p.end()

        self._preview.setText("")
        self._preview.setPixmap(out)
