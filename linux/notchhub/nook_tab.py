"""Nook tab: horizontal modular strip (Music, Calendar, Notes, Timer, Tasks, Clipboard, Actions)."""

from __future__ import annotations

import datetime
import time
import shutil
import subprocess
from pathlib import Path
from typing import Callable

from PyQt6.QtCore import QLocale, QProcess, QTime, Qt, QUrl, pyqtSignal
from PyQt6.QtGui import QPixmap
from PyQt6.QtNetwork import QNetworkAccessManager, QNetworkReply, QNetworkRequest
from PyQt6.QtWidgets import (
    QApplication,
    QCheckBox,
    QFrame,
    QGraphicsBlurEffect,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QPushButton,
    QScrollArea,
    QSlider,
    QStyle,
    QStyleOptionSlider,
    QTextEdit,
    QTimeEdit,
    QVBoxLayout,
    QWidget,
)

from .appearance import music_accent, rounded_cover, set_symbol
from .vinyl import VinylWidget
from .localization import tr
from .mirror_tab import MirrorTabWidget
from .managers import NOTE_COLORS, NotesManager, TasksManager, TimerManager
from .settings_store import NotchSettings
from .system_linux import MediaState, MprisController


def _make_card(width: int) -> QFrame:
    card = QFrame()
    card.setObjectName("nookCard")
    card.setFixedWidth(width)
    card.setFixedHeight(168)
    card.setStyleSheet(
        "QFrame#nookCard { background: rgba(255,255,255,12); border: 1px solid rgba(255,255,255,15); border-radius: 19px; }"
    )
    return card


def _icon_btn(text: str, tooltip: str = "", size: int = 28) -> QPushButton:
    btn = QPushButton(text)
    btn.setFixedSize(size, size)
    if tooltip:
        btn.setToolTip(tooltip)
    btn.setCursor(Qt.CursorShape.PointingHandCursor)
    btn.setStyleSheet(
        "QPushButton { background: #18181c; color: #f2f2f7; border: none; border-radius: 8px; font-size: 13px; }"
        "QPushButton:hover { background: #2c2c32; }"
    )
    return btn


class _SeekSlider(QSlider):
    """Treat the entire groove as a drag target, including an ordinary click."""

    def _move_to(self, event) -> None:
        option = QStyleOptionSlider()
        self.initStyleOption(option)
        handle = self.style().subControlRect(
            QStyle.ComplexControl.CC_Slider, option, QStyle.SubControl.SC_SliderHandle, self
        )
        self.setSliderPosition(QStyle.sliderValueFromPosition(
            self.minimum(), self.maximum(), round(event.position().x() - handle.width() / 2),
            max(1, self.width() - handle.width()), option.upsideDown
        ))

    def mousePressEvent(self, event) -> None:  # noqa: N802
        if event.button() == Qt.MouseButton.LeftButton:
            self.setSliderDown(True)
            self._move_to(event)
            event.accept()
        else:
            event.ignore()

    def mouseMoveEvent(self, event) -> None:  # noqa: N802
        if self.isSliderDown():
            self._move_to(event)

    def mouseReleaseEvent(self, event) -> None:  # noqa: N802
        if self.isSliderDown() and event.button() == Qt.MouseButton.LeftButton:
            self._move_to(event)
            self.setSliderDown(False)
            event.accept()


class NookTabWidget(QWidget):
    """Horizontal scrollable strip of NotchHub Nook widgets."""

    cover_changed = pyqtSignal(QPixmap)
    editing_changed = pyqtSignal(bool)
    open_tray_requested = pyqtSignal()

    def __init__(
        self,
        mpris: MprisController,
        notes: NotesManager,
        tasks: TasksManager,
        timer: TimerManager,
        parent: QWidget | None = None,
    ) -> None:
        super().__init__(parent)
        self._language = "en"
        self._titles = []
        self._mpris = mpris
        self._notes = notes
        self._tasks = tasks
        self._timer = timer
        self._net = QNetworkAccessManager(self)
        self._art_replies: set[QNetworkReply] = set()
        self._current_art_url = ""
        self._accent_theme = "Blue"
        self._source = ""
        self._art_retry_at = None
        self._seek_track = None
        self._duration = 0
        self._clipboard_items: list[str] = []

        root = QVBoxLayout(self)
        root.setContentsMargins(0, 0, 0, 0)
        root.setSpacing(0)

        self._scroll = QScrollArea()
        self._scroll.setWidgetResizable(True)
        self._scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAsNeeded)
        self._scroll.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self._scroll.setFrameShape(QFrame.Shape.NoFrame)
        self._scroll.setStyleSheet(
            "QScrollArea { background: transparent; border: none; }"
            "QScrollBar:horizontal { height: 4px; background: transparent; }"
            "QScrollBar::handle:horizontal { background: #333338; border-radius: 2px; }"
            "QScrollBar::add-line:horizontal, QScrollBar::sub-line:horizontal { width: 0px; }"
        )

        self._strip = QWidget()
        self._strip.setObjectName("strip")
        self._strip.setStyleSheet("QWidget#strip { background: transparent; }")
        self._scroll.viewport().setStyleSheet("background: transparent;")
        self._strip_layout = QHBoxLayout(self._strip)
        self._strip_layout.setContentsMargins(0, 4, 0, 4)
        self._strip_layout.setSpacing(12)
        self._strip_layout.addStretch(1)

        # Build modular cards
        self._music_card = self._build_music_card()
        self._mirror_card = MirrorTabWidget()
        self._mirror_card.setFixedSize(168, 168)
        self._mirror_card.hide()
        self._calendar_card = self._build_calendar_card()
        self._timer_card = self._build_timer_card()
        self._notes_card = self._build_notes_card()
        self._tasks_card = self._build_tasks_card()
        self._clipboard_card = self._build_clipboard_card()
        self._actions_card = self._build_actions_card()

        for card in (
            self._music_card,
            self._mirror_card,
            self._calendar_card,
            self._timer_card,
            self._notes_card,
            self._tasks_card,
            self._clipboard_card,
            self._actions_card,
        ):
            self._strip_layout.addWidget(card)

        self._empty = QLabel("Enable widgets in Settings to fill your Nook")
        self._titles.append((self._empty, "Enable widgets in Settings to fill your Nook"))
        self._empty.setStyleSheet("color: #b7b7bf; font-size: 13px;")
        self._strip_layout.addWidget(self._empty)
        self._strip_layout.addStretch(1)
        self._scroll.setWidget(self._strip)
        root.addWidget(self._scroll)

        self._clipboard_enabled = False
        self._glow_enabled = False
        self._playing = False

    # ------------------------------------------------------------------
    # Settings application
    # ------------------------------------------------------------------
    def apply_settings(self, s: NotchSettings, available_width: int = 478) -> None:
        if self._language != s.language:
            self._language = s.language
            self._query_date = None
            for widget, title in self._titles:
                widget.setText(tr(title, s.language))
            self._note_edit.setPlaceholderText(tr("Jot something down…", s.language))
            self._task_input.setPlaceholderText(tr("Add a task…", s.language))
            if not self._timer.items and self._timers.count():
                self._timers.itemAt(0).widget().setText(tr("Choose a duration and press +", s.language))
            if not self._clipboard_items:
                self._refresh_clipboard_ui()
        clipboard = s.enable_nook and s.widget_clipboard
        if self._clipboard_enabled != clipboard:
            self._clipboard_enabled = clipboard
            cb = QApplication.clipboard()
            if cb is not None:
                if clipboard:
                    cb.dataChanged.connect(self._on_clipboard_changed)
                    self._on_clipboard_changed()
                else:
                    try:
                        cb.dataChanged.disconnect(self._on_clipboard_changed)
                    except TypeError:
                        pass
                    self._clear_clipboard()
        self._accent_theme = s.accent_theme
        self._vinyl.accent = music_accent(self._source, s.accent_theme)
        self._vinyl.setVisible(s.player_style == "vinyl")
        self._art_label.setVisible(s.player_style != "vinyl")
        self._glow_enabled = s.ambient_glow
        self._update_glow()
        self._scrubber.setVisible(s.show_track_progress)
        self._elapsed.setVisible(s.show_track_progress)
        self._remaining.setVisible(s.show_track_progress)
        self._music_card.setVisible(s.widget_music)
        self._mirror_card.setVisible(s.enable_nook and s.widget_mirror)
        self._calendar_card.setVisible(s.widget_calendar and s.enable_nook)
        if s.widget_calendar and s.enable_nook:
            self.update_clock()
        else:
            self._query_date = None
            if self._calendar_process:
                process = self._calendar_process
                self._calendar_process = None
                process.kill()
            self._agenda.clear()
            self._agenda.setToolTip("")
        self._timer_card.setVisible(s.widget_timer)
        self._notes_card.setVisible(s.widget_notes)
        self._tasks_card.setVisible(s.widget_tasks)
        self._clipboard_card.setVisible(s.widget_clipboard)
        self._actions_card.setVisible(s.widget_actions)
        others = any((s.widget_mirror, s.widget_calendar, s.widget_timer, s.widget_notes, s.widget_tasks,
                      s.widget_clipboard, s.widget_actions))
        self._music_card.setFixedWidth(266 if others else max(266, min(available_width, 478)))
        self._empty.setVisible(not (others or s.widget_music))

    def content_width(self) -> int:
        return self._strip_layout.sizeHint().width()

    # ------------------------------------------------------------------
    # 1. Music Card
    # ------------------------------------------------------------------
    def _build_music_card(self) -> QFrame:
        card = _make_card(266)
        lay = QVBoxLayout(card)
        lay.setContentsMargins(14, 11, 14, 11)
        lay.setSpacing(3)

        top = QHBoxLayout()
        top.setSpacing(10)

        artwork = QPushButton()
        artwork.setFixedSize(84, 84)
        artwork.setStyleSheet("background: transparent; border: none;")
        artwork.setCursor(Qt.CursorShape.PointingHandCursor)
        artwork.setToolTip("Show player")
        artwork.setAccessibleName("Show player")
        artwork.clicked.connect(lambda: self._mpris.raise_player())
        self._halo = QLabel(artwork)
        self._halo.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        self._halo.setGeometry(7, 7, 70, 70)
        self._halo.setScaledContents(True)
        self._halo.setStyleSheet("background: transparent; border: none;")
        blur = QGraphicsBlurEffect(self._halo)
        blur.setBlurRadius(13)
        self._halo.setGraphicsEffect(blur)
        self._halo.hide()
        self._art_label = QLabel("♪", artwork)
        self._art_label.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        self._art_label.move(8, 8)
        self._art_label.setFixedSize(68, 68)
        self._art_label.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self._art_label.setStyleSheet(
            "background: qlineargradient(x1:0,y1:0,x2:1,y2:1,stop:0 #348875,stop:1 #263140); "
            "color: white; border-radius: 14px; font-size: 30px; border: none;"
        )
        self._vinyl = VinylWidget(artwork)
        self._vinyl.setGeometry(0, 7, 84, 70)
        top.addWidget(artwork)

        meta = QVBoxLayout()
        meta.setSpacing(3)
        meta.addStretch()
        self._track_title = QLabel(tr("Nothing Playing", self._language))
        self._track_title.setStyleSheet("color: white; font-size: 15px; font-weight: 600;")
        self._track_artist = QLabel(tr("Start music in a player", self._language))
        self._track_artist.setStyleSheet("color: #b8b8c0; font-size: 12px;")
        for label in (self._track_title, self._track_artist):
            label.setTextFormat(Qt.TextFormat.PlainText)
            meta.addWidget(label)

        controls = QHBoxLayout()
        controls.setSpacing(6)
        for symbol, tip, action in (
            ("previous", "Previous", self._mpris.previous_track),
            ("play", "Play / Pause", self._mpris.play_pause),
            ("next", "Next", self._mpris.next_track),
        ):
            button = _icon_btn("", tip, 32)
            button.setStyleSheet(
                "QPushButton { background: transparent; border: none; border-radius: 16px; }"
                "QPushButton:hover { background: rgba(255,255,255,26); }"
                "QPushButton:pressed { background: rgba(255,255,255,45); }"
            )
            set_symbol(button, symbol, 19 if symbol == "play" else 16)
            if symbol != "play":
                direction = -1 if symbol == "previous" else 1
                button.clicked.connect(lambda _, d=direction: self._vinyl.skip(d))
            button.clicked.connect(action)
            controls.addWidget(button)
            if symbol == "play":
                self._play_btn = button
        controls.addStretch()
        meta.addLayout(controls)
        meta.addStretch()
        top.addLayout(meta, 1)
        lay.addLayout(top, 1)

        self._scrubber = _SeekSlider(Qt.Orientation.Horizontal)
        self._scrubber.setFixedHeight(20)
        self._scrubber.setEnabled(False)
        self._scrubber.setCursor(Qt.CursorShape.PointingHandCursor)
        self._scrubber.setRange(0, 1000)
        self._scrubber.setValue(0)
        self._scrubber.setStyleSheet(
            "QSlider::groove:horizontal { height: 4px; background: #515155; border-radius: 2px; }"
            "QSlider::sub-page:horizontal { background: #ffffff; border-radius: 2px; }"
            "QSlider::handle:horizontal { width: 10px; height: 10px; margin: -3px 0; background: #ffffff; border-radius: 5px; }"
        )
        self._scrubber.sliderMoved.connect(self._preview_seek)
        self._scrubber.sliderReleased.connect(self._commit_seek)
        self._scrubber.actionTriggered.connect(self._slider_action)
        lay.addWidget(self._scrubber)

        footer = QHBoxLayout()
        self._elapsed = QLabel()
        self._track_source = QLabel()
        self._remaining = QLabel()
        for label in (self._elapsed, self._track_source, self._remaining):
            label.setTextFormat(Qt.TextFormat.PlainText)
            label.setStyleSheet("color: #b6b6bd; font-size: 11px;")
        footer.addWidget(self._elapsed)
        footer.addStretch()
        footer.addWidget(self._track_source)
        footer.addStretch()
        footer.addWidget(self._remaining)
        lay.addLayout(footer)
        return card

    def _slider_action(self, action: int) -> None:
        # Keyboard and wheel actions do not emit sliderReleased.
        if not self._scrubber.isSliderDown():
            self._commit_seek()

    def _commit_seek(self) -> None:
        if self._seek_track is not None:
            value = self._scrubber.sliderPosition()
            self._preview_seek(value)
            self._mpris.seek_fraction(value / self._scrubber.maximum())

    def _preview_seek(self, value: int) -> None:
        self._show_time(self._duration * value // self._scrubber.maximum())

    def _show_time(self, elapsed: int) -> None:
        remaining = self._duration - elapsed
        self._elapsed.setText(f"{elapsed // 60}:{elapsed % 60:02}" if self._duration else "")
        self._remaining.setText(f"−{remaining // 60}:{remaining % 60:02}" if self._duration else "")

    def update_media(self, state: MediaState) -> None:
        playing = state.active and state.playing
        if playing != self._playing:
            set_symbol(self._play_btn, "pause" if playing else "play", 19)
            self._playing = playing
        width = self._music_card.width() - 128
        title = (state.title or tr("Unknown Track", self._language)) if state.active else tr("Nothing Playing", self._language)
        artist = (state.artist or state.album or tr("Unknown Artist", self._language)) if state.active else tr("Start music in a player", self._language)
        for label, text in ((self._track_title, title), (self._track_artist, artist)):
            label.setToolTip(text)
            label.setText(label.fontMetrics().elidedText(" ".join(text.split()), Qt.TextElideMode.ElideRight, width))
        source = state.player_name if state.active else ""
        if state.is_live:
            source = f"● LIVE  {source}"
        self._track_source.setStyleSheet(f"color: {'#ff7970' if state.is_live else '#82dec9'}; font-size: 11px;")
        self._track_source.setText(self._track_source.fontMetrics().elidedText(
            source, Qt.TextElideMode.ElideRight, width - 12
        ))
        timed = state.active and not state.is_live and state.length_us > 0
        self._duration = state.length_us // 1_000_000 if timed else 0
        track = (state.bus_name, state.track_id, state.title) if timed and state.can_seek else None
        if track != self._seek_track:
            self._seek_track = None
            self._scrubber.setSliderDown(False)
            self._seek_track = track
        self._scrubber.setEnabled(track is not None)
        self._scrubber.setToolTip("Seeking unavailable" if timed and not state.can_seek else "")
        if not self._scrubber.isSliderDown():
            self._scrubber.setValue(1000 if state.is_live else int(state.progress * 1000))
            self._show_time(min(self._duration, max(0, state.position_us // 1_000_000)))
        self._source = state.source
        self._vinyl.accent = music_accent(state.source, self._accent_theme)
        self._vinyl.set_media(state)
        self._load_art(state.art_url if state.active else "")
        self._update_glow()

    def _update_glow(self) -> None:
        self._halo.setVisible(self._glow_enabled and self._playing and not self._halo.pixmap().isNull())

    def _load_art(self, url: str) -> None:
        if url == self._current_art_url and (self._art_retry_at is None or time.monotonic() < self._art_retry_at):
            return
        self._current_art_url = url
        self._art_retry_at = None
        self._vinyl.set_cover(QPixmap())
        self.cover_changed.emit(QPixmap())
        self._halo.clear()
        self._art_label.setText("♪")
        if not url:
            return
        if url.startswith("file://") or url.startswith("/"):
            local_path = QUrl(url).toLocalFile() if url.startswith("file://") else url
            pm = QPixmap(local_path)
            if not pm.isNull():
                self._set_art_pixmap(pm)
            else:
                self._art_retry_at = time.monotonic() + 8
            return
        if url.startswith(("http://", "https://")):
            request = QNetworkRequest(QUrl(url))
            request.setTransferTimeout(10000)
            reply = self._net.get(request)
            self._art_replies.add(reply)
            reply.finished.connect(lambda r=reply, u=url: self._on_art_downloaded(r, u))

    def _on_art_downloaded(self, reply: QNetworkReply, expected_url: str) -> None:
        try:
            if expected_url != self._current_art_url:
                return
            if reply.error() == QNetworkReply.NetworkError.NoError:
                pm = QPixmap()
                if pm.loadFromData(bytes(reply.readAll())):
                    self._set_art_pixmap(pm)
                    return
            self._art_retry_at = time.monotonic() + 8
        finally:
            self._art_replies.discard(reply)
            reply.deleteLater()

    def close_resources(self) -> None:
        self._mirror_card.stop_camera()
        if self._clipboard_enabled:
            self._clipboard_enabled = False
            cb = QApplication.clipboard()
            if cb is not None:
                try:
                    cb.dataChanged.disconnect(self._on_clipboard_changed)
                except TypeError:
                    pass
        if self._calendar_process is not None:
            proc = self._calendar_process
            self._calendar_process = None
            if proc.state() != QProcess.ProcessState.NotRunning:
                proc.kill()
                proc.waitForFinished(300)
        for reply in list(self._art_replies):
            reply.abort()
        self._art_replies.clear()
        self._net.clearConnectionCache()

    def _set_art_pixmap(self, pm: QPixmap) -> None:
        self._vinyl.set_cover(pm)
        self.cover_changed.emit(pm)
        scaled = rounded_cover(pm, self._art_label.width(), 14)
        self._halo.setPixmap(scaled)
        self._update_glow()
        self._art_label.setPixmap(scaled)

    # ------------------------------------------------------------------
    # 2. Calendar & Clock Card
    # ------------------------------------------------------------------
    def _build_calendar_card(self) -> QFrame:
        card = _make_card(172)
        lay = QVBoxLayout(card)
        lay.setContentsMargins(12, 10, 12, 10)
        lay.setSpacing(6)

        self._clock_label = QLabel()
        self._clock_label.setStyleSheet("color: #ffffff; font-size: 26px; font-weight: 700; border: none;")
        self._date_label = QLabel()
        self._date_label.setStyleSheet("color: #ff6b6b; font-size: 11px; font-weight: 600; border: none;")
        lay.addWidget(self._clock_label)
        lay.addWidget(self._date_label)

        self._week_row = QHBoxLayout()
        self._week_row.setSpacing(3)
        self._week_labels = []
        self._selected_date = None
        self._calendar_day = None
        for index in range(7):
            lbl = QPushButton()
            lbl.clicked.connect(lambda _, i=index: self._select_day(i))
            lbl.setFixedSize(20, 32)
            self._week_labels.append(lbl)
            self._week_row.addWidget(lbl)
        lay.addLayout(self._week_row)
        self._agenda = QLabel()
        self._agenda.setTextFormat(Qt.TextFormat.PlainText)
        self._agenda.setStyleSheet("color:#b7b7bf; font-size:11px;")
        self._agenda.setWordWrap(True)
        lay.addWidget(self._agenda, 1)
        self._calendar_process = None
        self._query_date = None
        return card

    def _select_day(self, index):
        today = datetime.date.today()
        self._selected_date = today + datetime.timedelta(days=index - today.weekday())
        self.update_clock()

    def _load_events(self):
        if self._calendar_process:
            self._calendar_process.kill()
        process = QProcess(self)
        self._calendar_process = process

        def loaded(code, status):
            if self._calendar_process is process and not self._calendar_card.isHidden():
                text = bytes(process.readAllStandardOutput()).decode(errors="replace").strip()
                empty = tr("Calendar unavailable" if code else "No events", self._language)
                self._agenda.setText(empty if code else text or empty)
                self._agenda.setToolTip(self._agenda.text())
                self._calendar_process = None
            process.deleteLater()

        process.finished.connect(loaded)
        process.errorOccurred.connect(
            lambda error: loaded(1, None) if error == QProcess.ProcessError.FailedToStart else None)
        day = self._selected_date.isoformat()
        process.start("khal", ["list", "--day-format", "", "--format", "{start-time} {title}", day, "1d"])

    def update_clock(self) -> None:
        now = datetime.datetime.now()
        self._clock_label.setText(now.strftime("%H:%M"))
        if self._calendar_day != now.date():
            self._calendar_day = self._selected_date = now.date()
        locale = QLocale(self._language)
        self._date_label.setText(locale.toString(self._selected_date, "dddd, d MMM"))
        if not self._calendar_card.isHidden() and self._selected_date != self._query_date:
            self._query_date = self._selected_date
            self._agenda.clear()
            self._agenda.setToolTip("")
            if shutil.which("khal"):
                self._load_events()
            else:
                self._agenda.setText(tr("Configure khal for events", self._language))
        monday = now.date() - datetime.timedelta(days=now.weekday())
        days = "ПВСЧПСВ" if self._language == "ru" else "MTWTFSS"
        for i, lbl in enumerate(self._week_labels):
            d = monday + datetime.timedelta(days=i)
            is_today = d == self._selected_date
            lbl.setText(f"{days[i]}\n{d.day}")
            if is_today:
                lbl.setStyleSheet(
                    "background: #ffffff; color: #000000; border-radius: 6px; font-size: 9px; font-weight: 700; border: none;"
                )
            else:
                lbl.setStyleSheet(
                    "background: transparent; color: #8e8e93; font-size: 9px; border: none;"
                )

    # ------------------------------------------------------------------
    # 3. Timer Card
    # ------------------------------------------------------------------
    def _build_timer_card(self) -> QFrame:
        card = _make_card(212)
        lay = QVBoxLayout(card)
        lay.setContentsMargins(10, 10, 10, 10)
        picker = QHBoxLayout()
        self._duration_picker = QTimeEdit(QTime(0, 5))
        self._duration_picker.setDisplayFormat("HH:mm:ss")
        self._duration_picker.setStyleSheet("background: #29292e; color: white; border-radius: 6px; padding: 4px;")
        picker.addWidget(self._duration_picker, 1)
        for label, seconds in (("1m", 60), ("5m", 300), ("+", 0)):
            button = _icon_btn(label, "Start timer", 26)
            button.clicked.connect(lambda _, n=seconds: self._start_timer(n))
            picker.addWidget(button)
        lay.addLayout(picker)
        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setStyleSheet("background: transparent; border: none;")
        container = QWidget()
        self._timers = QVBoxLayout(container)
        self._timers.setContentsMargins(0, 0, 0, 0)
        self._timers.setAlignment(Qt.AlignmentFlag.AlignTop)
        self._timer_labels = {}
        scroll.setWidget(container)
        lay.addWidget(scroll)
        self.update_timer_display()
        return card

    def _start_timer(self, seconds):
        self._timer.start(seconds or QTime(0, 0).secsTo(self._duration_picker.time()))
        self.update_timer_display()

    def _change_timer(self, timer, remove):
        if timer in self._timer.items:
            if remove:
                self._timer.items.remove(timer)
            else:
                timer.running = not timer.running
            self.update_timer_display()

    def update_timer_display(self):
        if list(self._timer_labels) != self._timer.items or not self._timers.count():
            while self._timers.count():
                row = self._timers.takeAt(0).widget()
                row.hide()
                row.deleteLater()
            self._timer_labels.clear()
            if not self._timer.items:
                hint = QLabel(tr("Choose a duration and press +", self._language))
                hint.setStyleSheet("color: #acacb4; font-size: 11px;")
                hint.setWordWrap(True)
                self._timers.addWidget(hint)
            for timer in self._timer.items:
                row = QWidget()
                layout = QHBoxLayout(row)
                layout.setContentsMargins(0, 0, 0, 0)
                label = QLabel()
                label.setStyleSheet("font-size: 17px; color: white;")
                pause = _icon_btn("", "Pause / Resume", 25)
                remove = _icon_btn("×", "Remove", 25)
                pause.clicked.connect(lambda _, t=timer: self._change_timer(t, False))
                remove.clicked.connect(lambda _, t=timer: self._change_timer(t, True))
                layout.addWidget(label, 1)
                layout.addWidget(pause)
                layout.addWidget(remove)
                self._timers.addWidget(row)
                self._timer_labels[timer] = label, pause
        for timer, (label, pause) in self._timer_labels.items():
            label.setText(timer.formatted)
            pause.setText("Ⅱ" if timer.running else "▶")

    # ------------------------------------------------------------------
    # 4. Quick Notes Card
    # ------------------------------------------------------------------
    def _build_notes_card(self) -> QFrame:
        card = _make_card(232)
        lay = QVBoxLayout(card)
        lay.setContentsMargins(13, 12, 13, 12)
        lay.setSpacing(6)

        hdr = QHBoxLayout()
        lbl = QLabel("Notes")
        self._titles.append((lbl, "Notes"))
        lbl.setStyleSheet("color: #f3f3f6; font-size: 13px; font-weight: 600; border: none;")
        hdr.addWidget(lbl)
        hdr.addStretch(1)

        self._active_note_id = self._notes.notes[0].id
        self._note_index = QLabel()
        self._note_index.setStyleSheet("color: #b7b7bf; font-size: 10px;")
        for text, action in (("‹", -1), ("›", 1), ("+", 0)):
            if action == 1:
                hdr.addWidget(self._note_index)
            button = _icon_btn(text, "New note" if not action else "Switch note", 19)
            button.clicked.connect(lambda _, delta=action: self._switch_note(delta))
            hdr.addWidget(button)
        hdr.setSpacing(3)
        for color in NOTE_COLORS[:4]:
            dot = QPushButton()
            dot.setFixedSize(12, 12)
            dot.setCursor(Qt.CursorShape.PointingHandCursor)
            dot.setStyleSheet(f"background: {color}; border-radius: 6px; border: none;")
            dot.clicked.connect(lambda _, c=color: self._set_note_color(c))
            hdr.addWidget(dot)
        lay.addLayout(hdr)

        formats = QHBoxLayout()
        self._formats = {}
        for label, style in (("B", "bold"), ("I", "italic"), ("U", "underline")):
            button = _icon_btn(label, style.title(), 20)
            button.setCheckable(True)
            button.setStyleSheet("QPushButton {color:white; border-radius:4px;} QPushButton:checked {background:#378271;}")
            button.clicked.connect(lambda checked, key=style: self._format_note(key, checked))
            self._formats[style] = button
            formats.addWidget(button)
        formats.addStretch()
        lay.addLayout(formats)
        self._note_edit = QTextEdit()
        self._note_edit.setAcceptRichText(False)
        self._note_edit.setPlaceholderText("Jot something down…")
        self._note_edit.setPlainText(self._notes.notes[0].text)
        self._apply_note_accent(self._notes.notes[0].color)
        self._sync_format(self._notes.notes[0])
        self._note_edit.textChanged.connect(self._on_note_changed)
        self._note_edit.focusInEvent = self._wrap_focus(self._note_edit.focusInEvent, True)
        self._note_edit.focusOutEvent = self._wrap_focus(self._note_edit.focusOutEvent, False)
        lay.addWidget(self._note_edit, 1)
        self._note_index.setText(f"1/{len(self._notes.notes)}")
        return card

    def _switch_note(self, delta):
        notes = self._notes.notes
        current = next(i for i, note in enumerate(notes) if note.id == self._active_note_id)
        if not delta:
            self._notes.add_note()
        index = (current + delta) % len(notes) if delta else 0
        note = notes[index]
        self._active_note_id = note.id
        self._note_edit.blockSignals(True)
        self._note_edit.setPlainText(note.text)
        self._note_edit.blockSignals(False)
        self._apply_note_accent(note.color)
        self._sync_format(note)
        self._note_index.setText(f"{index + 1}/{len(notes)}")

    def _wrap_focus(self, orig: Callable, entering: bool) -> Callable:
        def handler(event) -> None:
            self.editing_changed.emit(entering)
            orig(event)
        return handler

    def _format_note(self, style, checked):
        note = next(n for n in self._notes.notes if n.id == self._active_note_id)
        setattr(note, style, checked)
        self._notes.save()
        self._sync_format(note)

    def _sync_format(self, note):
        font = self._note_edit.font()
        font.setBold(note.bold)
        font.setItalic(note.italic)
        font.setUnderline(note.underline)
        self._note_edit.setFont(font)
        for key, button in self._formats.items():
            button.setChecked(getattr(note, key))

    def _apply_note_accent(self, color: str) -> None:
        self._note_edit.setStyleSheet(
            f"QTextEdit {{ background: #121215; color: #f2f2f7; border: 1px solid {color}55; "
            f"border-radius: 8px; padding: 5px; font-size: 11px; }}"
        )

    def _set_note_color(self, color: str) -> None:
        self._notes.set_color(self._active_note_id, color)
        self._apply_note_accent(color)

    def _on_note_changed(self) -> None:
        self._notes.update_note(self._active_note_id, self._note_edit.toPlainText())

    # ------------------------------------------------------------------
    # 5. Tasks Card
    # ------------------------------------------------------------------
    def _build_tasks_card(self) -> QFrame:
        card = _make_card(208)
        lay = QVBoxLayout(card)
        lay.setContentsMargins(13, 12, 13, 12)
        lay.setSpacing(5)

        hdr = QLabel("Tasks")
        self._titles.append((hdr, "Tasks"))
        hdr.setStyleSheet("color: #f3f3f6; font-size: 13px; font-weight: 600; border: none;")
        lay.addWidget(hdr)

        self._task_input = QLineEdit()
        self._task_input.setPlaceholderText("Add a task…")
        self._task_input.setStyleSheet(
            "QLineEdit { background: #303033; color: white; border: 1px solid #404044; "
            "border-radius: 9px; padding: 6px 9px; font-size: 12px; }"
            "QLineEdit:focus { border-color: #72d9c2; }"
        )
        self._task_input.returnPressed.connect(self._add_task)
        self._task_input.focusInEvent = self._wrap_focus(self._task_input.focusInEvent, True)
        self._task_input.focusOutEvent = self._wrap_focus(self._task_input.focusOutEvent, False)
        lay.addWidget(self._task_input)

        self._tasks_container = QVBoxLayout()
        self._tasks_container.setSpacing(3)
        lay.addLayout(self._tasks_container)
        lay.addStretch(1)
        self._refresh_tasks_ui()
        return card

    def _add_task(self) -> None:
        text = self._task_input.text().strip()
        if not text:
            return
        self._tasks.add_task(text)
        self._task_input.clear()
        self._refresh_tasks_ui()

    def _refresh_tasks_ui(self) -> None:
        while self._tasks_container.count():
            item = self._tasks_container.takeAt(0)
            if item.widget():
                item.widget().deleteLater()
        for task in self._tasks.tasks[:4]:
            row = QWidget()
            row.setStyleSheet("background: transparent; border: none;")
            rlay = QHBoxLayout(row)
            rlay.setContentsMargins(0, 0, 0, 0)
            rlay.setSpacing(4)
            cb = QCheckBox()
            cb.setChecked(task.done)
            cb.setStyleSheet(
                "QCheckBox::indicator { width: 13px; height: 13px; border-radius: 7px; border: 1px solid #92929c; }"
                "QCheckBox::indicator:checked { background: #82dec9; border: 1px solid #82dec9; }"
                f"QCheckBox {{ color: {'#96969e' if task.done else '#f2f2f7'}; font-size: 11px; border: none; }}"
            )
            cb.ensurePolished()
            caption = cb.fontMetrics().elidedText(task.title, Qt.TextElideMode.ElideRight, 134)
            cb.setText(caption.replace("&", "&&"))
            cb.stateChanged.connect(lambda _, tid=task.id: self._toggle_task(tid))
            del_btn = QPushButton("×")
            del_btn.setFixedSize(16, 16)
            del_btn.setStyleSheet(
                "QPushButton { background: transparent; color: #aaaab2; border: none; font-size: 12px; }"
                "QPushButton:hover { color: #ff6b6b; }"
            )
            del_btn.clicked.connect(lambda _, tid=task.id: self._delete_task(tid))
            rlay.addWidget(cb, 1)
            rlay.addWidget(del_btn)
            self._tasks_container.addWidget(row)

    def _toggle_task(self, task_id: str) -> None:
        self._tasks.toggle_task(task_id)
        self._refresh_tasks_ui()

    def _delete_task(self, task_id: str) -> None:
        self._tasks.delete_task(task_id)
        self._refresh_tasks_ui()

    # ------------------------------------------------------------------
    # 6. Clipboard History Card
    # ------------------------------------------------------------------
    def _build_clipboard_card(self) -> QFrame:
        card = _make_card(204)
        lay = QVBoxLayout(card)
        lay.setContentsMargins(13, 12, 13, 12)
        lay.setSpacing(5)

        hdr_row = QHBoxLayout()
        hdr = QLabel("Clipboard")
        self._titles.append((hdr, "Clipboard"))
        hdr.setStyleSheet("color: #f3f3f6; font-size: 13px; font-weight: 600; border: none;")
        clear_btn = QPushButton("Clear")
        self._titles.append((clear_btn, "Clear"))
        clear_btn.setCursor(Qt.CursorShape.PointingHandCursor)
        clear_btn.setStyleSheet(
            "QPushButton { background: transparent; color: #aaaab2; border: none; font-size: 10px; }"
            "QPushButton:hover { color: #ffffff; }"
        )
        clear_btn.clicked.connect(self._clear_clipboard)
        hdr_row.addWidget(hdr)
        hdr_row.addStretch(1)
        hdr_row.addWidget(clear_btn)
        lay.addLayout(hdr_row)

        self._cb_layout = QVBoxLayout()
        self._cb_layout.setSpacing(4)
        lay.addLayout(self._cb_layout)
        lay.addStretch(1)
        self._refresh_clipboard_ui()
        return card

    def _on_clipboard_changed(self) -> None:
        cb = QApplication.clipboard()
        if cb is None:
            return
        text = cb.text().strip()
        if not text:
            return
        if text in self._clipboard_items:
            self._clipboard_items.remove(text)
        self._clipboard_items.insert(0, text)
        self._clipboard_items = self._clipboard_items[:20]
        self._refresh_clipboard_ui()

    def _clear_clipboard(self) -> None:
        self._clipboard_items.clear()
        self._refresh_clipboard_ui()

    def _refresh_clipboard_ui(self) -> None:
        while self._cb_layout.count():
            item = self._cb_layout.takeAt(0)
            if item.widget():
                item.widget().deleteLater()
        if not self._clipboard_items:
            empty = QLabel(tr("Copy text to see history", self._language))
            empty.setStyleSheet("color: #aaaab2; font-size: 12px; border: none;")
            self._cb_layout.addWidget(empty)
            return
        for entry in self._clipboard_items[:4]:
            one_line = " ".join(entry.split())
            b = QPushButton()
            b.setCursor(Qt.CursorShape.PointingHandCursor)
            b.setStyleSheet(
                "QPushButton { text-align: left; background: #303033; color: #ededf1; border: none; "
                "border-radius: 8px; padding: 5px 8px; font-size: 12px; }"
                "QPushButton:hover { background: #404044; color: #ffffff; }"
            )
            b.ensurePolished()
            preview = b.fontMetrics().elidedText(one_line, Qt.TextElideMode.ElideRight, 156)
            b.setText(preview.replace("&", "&&"))
            b.clicked.connect(lambda _, t=entry: QApplication.clipboard().setText(t))
            self._cb_layout.addWidget(b)

    # ------------------------------------------------------------------
    # 7. Quick Actions Card
    # ------------------------------------------------------------------
    def _build_actions_card(self) -> QFrame:
        card = _make_card(150)
        lay = QVBoxLayout(card)
        lay.setContentsMargins(13, 12, 13, 12)
        lay.setSpacing(6)

        hdr = QLabel("Quick Actions")
        self._titles.append((hdr, "Quick Actions"))
        hdr.setStyleSheet("color: #f3f3f6; font-size: 13px; font-weight: 600; border: none;")
        lay.addWidget(hdr)

        for label, cb in (
            ("📷 Screenshot", self._take_screenshot),
            ("📁 Downloads", lambda: self._open_path(Path.home() / "Downloads")),
            ("🗂 Open Tray", self.open_tray_requested.emit),
        ):
            b = QPushButton(label)
            b.setCursor(Qt.CursorShape.PointingHandCursor)
            b.setStyleSheet(
                "QPushButton { text-align: left; background: #16161b; color: #f2f2f7; border: none; "
                "border-radius: 8px; padding: 7px 9px; font-size: 11px; }"
                "QPushButton:hover { background: #282830; }"
            )
            self._titles.append((b, label))
            b.clicked.connect(cb)
            lay.addWidget(b)
        lay.addStretch(1)
        return card

    @staticmethod
    def _take_screenshot() -> None:
        for cmd in (
            ["gnome-screenshot", "-i"],
            ["spectacle"],
            ["flameshot", "gui"],
            [
                "gdbus", "call", "--session",
                "--dest", "org.freedesktop.portal.Desktop",
                "--object-path", "/org/freedesktop/portal/desktop",
                "--method", "org.freedesktop.portal.Screenshot.Screenshot",
                "", "{'interactive': <true>}",
            ],
        ):
            if shutil.which(cmd[0]):
                subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                return

    @staticmethod
    def _open_path(path: Path) -> None:
        if shutil.which("xdg-open"):
            subprocess.Popen(
                ["xdg-open", str(path)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
