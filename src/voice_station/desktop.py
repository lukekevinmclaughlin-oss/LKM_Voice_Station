"""Floating Windows/Linux controls. The native Rust client owns all desktop I/O."""

from __future__ import annotations

import argparse
import array
import json
import math
import os
import secrets
import shutil
import sys
import time
from contextlib import suppress
from pathlib import Path

from PySide6.QtCore import QPointF, QRectF, QProcess, QProcessEnvironment, QSettings, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QIcon, QKeySequence, QLinearGradient, QPainter, QPen, QPixmap, QShortcut
from PySide6.QtWidgets import (
    QApplication,
    QCheckBox,
    QComboBox,
    QDialog,
    QDialogButtonBox,
    QFormLayout,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QMenu,
    QMessageBox,
    QPlainTextEdit,
    QPushButton,
    QSystemTrayIcon,
    QVBoxLayout,
    QWidget,
)

from .audio.utterance import DEFAULT_WAKE_PHRASE

LOCAL_VOICE = "Local Live"


def local_live_arguments():
    """Check the selected planner before launching a service or requesting capture."""
    from .audio import local_speech
    from .config import load_config, split_spec
    from .safety import egress

    cfg = load_config()
    if not egress.local_live_planner(cfg):
        raise ValueError("Choose a loopback vision planner in the Voice Station config for Local Live.")
    stt = cfg.stt
    if not egress.stt_is_local(stt, cfg) or split_spec(stt)[0] in egress.OFFLINE_STT:
        stt = local_speech.downloaded()
    if not stt:
        raise ValueError("Install a speech model or configure local speech recognition for Local Live.")
    return ["--provider", cfg.provider, "--decider", "local", "--stt", stt]


def executable(platform: str) -> str:
    name = f"voice-station-{platform}" + (".exe" if os.name == "nt" else "")
    root = Path(__file__).resolve().parents[2] / "clients" / "target"
    for folder in ("release", "debug"):
        path = root / folder / name
        if path.is_file():
            return str(path)
    return shutil.which(name) or name


class AnnotationLayer(QWidget):
    """One click-through overlay per monitor, in the coordinates of the captured display."""

    def __init__(self, screen):
        super().__init__(
            None,
            Qt.Tool
            | Qt.FramelessWindowHint
            | Qt.WindowStaysOnTopHint
            | Qt.WindowTransparentForInput
            | Qt.WindowDoesNotAcceptFocus,
        )
        self.setAttribute(Qt.WA_TranslucentBackground)
        self.setAttribute(Qt.WA_ShowWithoutActivating)
        self.setGeometry(screen.geometry())
        self.marks = []

    def clear(self):
        self.marks.clear()
        self.hide()

    def add(self, data):
        kind, args = data["kind"], data["args"]
        name = args.get("id")
        if kind == "clear":
            self.clear()
            return
        if name:
            self.marks = [m for m in self.marks if m["args"].get("id") != name]
        if kind == "erase":
            if not name:
                rect = QRectF(args["x"], args["y"], args["w"], args["h"])
                self.marks = [
                    m
                    for m in self.marks
                    if not rect.contains(
                        m["args"].get("x", m["args"].get("x1", 0)), m["args"].get("y", m["args"].get("y1", 0))
                    )
                ]
        else:
            self.marks = self.marks[-31:] + [data]
            if not args.get("keep"):
                QTimer.singleShot(6500, lambda: self.expire(data))
        self.setVisible(bool(self.marks))
        self.update()

    def expire(self, data):
        self.marks = [mark for mark in self.marks if mark is not data]
        if not self.marks:
            self.hide()
        self.update()

    def paintEvent(self, event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.Antialiasing)
        for mark in self.marks:
            painter.save()
            self.paint_mark(painter, mark)
            painter.restore()

    def paint_mark(self, painter, mark):
        kind, a = mark["kind"], mark["args"]
        fw, fh = mark["frame"]
        x, y, w, h = mark["region"]
        # Rust reports display coordinates in physical pixels on Windows.
        ratio = self.devicePixelRatioF() if os.name == "nt" else 1
        painter.translate(x / ratio - self.x(), y / ratio - self.y())
        sx, sy = w / fw / ratio, h / fh / ratio
        painter.scale(sx, sy)
        painter.setClipRect(QRectF(0, 0, fw, fh))
        p = QPointF(a.get("x", 0), a.get("y", 0))
        color = QColor(a.get("color", "#428bff"))
        if not color.isValid():
            color = QColor("#428bff")
        pen = QPen(color, a.get("width", 3) / sx, Qt.SolidLine, Qt.RoundCap, Qt.RoundJoin)
        painter.setPen(pen)
        label = a.get("label") or a.get("text", "")
        if kind in ("box", "ellipse", "highlight"):
            rect = QRectF(p.x(), p.y(), a["w"], a["h"])
            if kind == "highlight":
                color.setAlpha(63)
                painter.fillRect(rect, color)
            if kind == "ellipse":
                painter.drawEllipse(rect)
            else:
                painter.drawRoundedRect(rect, 5, 5)
        elif kind in ("circle", "point_at", "step"):
            r = a.get("r", 14)
            painter.drawEllipse(p, r, r)
            if kind == "step":
                label = f"{a['n']}  {label}"
        elif kind in ("arrow", "line"):
            start = QPointF(a["x1"], a["y1"])
            p = QPointF(a["x2"], a["y2"])
            painter.drawLine(start, p)
            if kind == "arrow":
                direction = math.atan2(start.y() - p.y(), start.x() - p.x())
                for angle in (direction - 0.48, direction + 0.48):
                    painter.drawLine(p, p + QPointF(math.cos(angle), math.sin(angle)) * (14 / sx))
        elif kind in ("stroke", "pen", "marker"):
            points = [QPointF(*pair) for pair in a.get("pts", [])]
            if not points:
                points = [p]
                for dx, dy in a.get("moves", []):
                    points.append(points[-1] + QPointF(dx, dy))
            if kind == "marker":
                painter.setOpacity(0.45)
            for start, end in zip(points, points[1:]):
                painter.drawLine(start, end)
        if label:
            painter.scale(1 / sx, 1 / sy)
            box = QRectF(0, 0, min(320, fw * sx), 200)
            flags = Qt.AlignLeft | Qt.TextWordWrap
            bounds = painter.boundingRect(box, flags, label[:400]).adjusted(-10, -6, 10, 6)
            bounds.moveTo(
                max(0, min(p.x() * sx + 16, fw * sx - bounds.width())),
                max(0, min(p.y() * sy + 14, fh * sy - bounds.height())),
            )
            painter.setBrush(QColor("#ef21354b"))
            painter.setPen(Qt.NoPen)
            painter.drawRoundedRect(bounds, 9, 9)
            painter.setPen(Qt.white)
            painter.drawText(bounds.adjusted(10, 6, -10, -6), flags, label[:400])


def audio_stream(kind, callback, blocksize):
    import sounddevice

    factory = sounddevice.RawInputStream if kind == "input" else sounddevice.RawOutputStream
    stream = None
    try:
        stream = factory(samplerate=24000, channels=1, dtype="int16", blocksize=blocksize, callback=callback)
        stream.start()
    except sounddevice.PortAudioError as error:
        if stream is not None:
            stream.close()
        raise RuntimeError(f"No {kind} device available") from error
    return stream


class VoiceOutput:
    """Bounded PCM playback. PortAudio pulls frames independently of the UI."""

    def __init__(self):
        self.stream = None
        self.queue = bytearray()

    def pull(self, out, frames, *_):
        # The callback runs on a separate thread. A replacement buffer on
        # interruption means it can never consume bytes from a new reply.
        queue = self.queue
        count = frames * 2
        out[:] = bytes(queue[:count]).ljust(count, b"\0")
        del queue[:count]

    def feed(self, samples):
        if len(samples) > 96000:
            return
        pcm = array.array("h", samples).tobytes()
        if len(self.queue) + len(pcm) <= 48000 * 12:
            self.queue.extend(pcm)
        if self.stream is None:
            self.stream = audio_stream("output", self.pull, 480)

    def interrupt(self):
        self.queue = bytearray()

    def close(self):
        self.interrupt()
        if self.stream is not None:
            stream, self.stream = self.stream, None
            with suppress(RuntimeError, OSError):
                stream.abort()
            with suppress(RuntimeError, OSError):
                stream.close()


class BarControl(QPushButton):
    """Vector controls have consistent metrics across Qt platform themes."""

    def __init__(self, symbol):
        super().__init__()
        self.symbol = symbol
        self.level = None

    def paintEvent(self, event):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        p.translate(self.width() / 2, self.height() / 2)
        filled = self.symbol in ("stop", "submit")
        if self.isDown():
            p.scale(0.92, 0.92)
        p.setPen(Qt.NoPen)
        if filled or self.underMouse():
            p.setBrush(Qt.white if filled else QColor(255, 255, 255, 39))
            p.drawEllipse(QPointF(), 14, 14)
        ink = QColor("#445d80") if filled else QColor("white")
        p.setPen(QPen(ink, 1.8, Qt.SolidLine, Qt.RoundCap, Qt.RoundJoin))
        p.setBrush(Qt.NoBrush)
        if self.symbol == "mic":
            if self.level is None:
                p.drawRoundedRect(QRectF(-3.3, -9, 6.6, 12.5), 3.3, 3.3)
                p.drawArc(QRectF(-6.5, -6.5, 13, 13), 180 * 16, 180 * 16)
                p.drawLine(0, 7, 0, 10)
                p.drawLine(-3, 10, 3, 10)
            else:
                for x, scale in zip((-6, -2, 2, 6), (5, 10, 8, 4)):
                    h = 1.5 + self.level * scale
                    p.drawLine(QPointF(x, -h), QPointF(x, h))
        elif self.symbol == "stop":
            p.setBrush(ink)
            p.drawRoundedRect(QRectF(-4, -4, 8, 8), 1.1, 1.1)
        elif self.symbol == "submit":
            p.drawLine(0, 6, 0, -6)
            p.drawLine(-5, -1, 0, -6)
            p.drawLine(5, -1, 0, -6)
        elif self.symbol == "resume":
            p.drawLine(-3, -6, 5, 0)
            p.drawLine(5, 0, -3, 6)
            p.drawLine(-3, 6, -3, -6)
        elif self.symbol == "options":
            for x in (-6, 0, 6):
                p.drawEllipse(QPointF(x, 0), 0.7, 0.7)


def draw_halo(painter, center, size):
    """Use the same open ring and fixed dot as the Mac cursor."""
    painter.save()
    painter.setRenderHint(QPainter.Antialiasing)
    painter.translate(center)
    painter.scale(size / 28, size / 28)
    for color, stroke, radius in (("#ffffff", 4.65, 3.5), ("#174bff", 2.25, 2.3)):
        painter.setBrush(Qt.NoBrush)
        painter.setPen(QPen(QColor(color), stroke))
        painter.drawEllipse(QPointF(), 10.1, 10.1)
        painter.setPen(Qt.NoPen)
        painter.setBrush(QColor(color))
        painter.drawEllipse(QPointF(), radius, radius)
    painter.restore()


def halo_icon():
    icon = QIcon()
    for size in (16, 20, 24, 32, 48, 64, 128, 256):
        pixels = QPixmap(size, size)
        pixels.fill(Qt.transparent)
        painter = QPainter(pixels)
        draw_halo(painter, QPointF(size / 2, size / 2), size)
        painter.end()
        icon.addPixmap(pixels)
    return icon


class Controls(QWidget):
    """The entire live connection, including microphone ownership, ends on Stop."""

    audio = Signal(int, bytes)

    def __init__(self, platform, fake=False):
        super().__init__(None, Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint)
        self.setAttribute(Qt.WA_TranslucentBackground)
        self.setWindowTitle("Voice Station")
        self.setWindowIcon(halo_icon())
        self.platform = platform
        self.layers = []
        self.tokens = 0
        self.playback = VoiceOutput()
        self.output_failed = False
        self.starting_live = False
        self.prompt = None
        self.recording = False
        self.taken_over = False
        self.recent = []
        self.fake = fake
        self.settings = QSettings("LKM", "Voice Station" if not fake else "Voice Station Fixture")
        self.brain = self.client = None
        self.stream = None
        self.ready = self.live = self.pending_mic = False
        self.generation = 0
        self.status = "Control computer"
        self.last_escape = -10.0
        self.drag_origin = None
        self.anchor = max(0, min(2, self.settings.value("position", 1, type=int)))
        self.audio.connect(self.chunk)
        self.setStyleSheet("""
            #request, #status { color: white; placeholder-text-color: #f1f5fe; font: 500 16px 'Segoe UI', sans-serif;
                border: none; background: transparent; }
            #status { font-size: 13px; padding-left: 31px; }
        """)
        row = QHBoxLayout(self)
        row.setContentsMargins(8, 6, 8, 6)
        row.setSpacing(3)
        self.options = self.button(row, "options", "Options", self.menu)
        self.field = QLineEdit()
        self.field.setObjectName("request")
        self.field.setPlaceholderText(self.status)
        self.field.setAccessibleName("Voice Station request")
        self.field.returnPressed.connect(self.submit)
        row.addWidget(self.field, 1)
        self.label = QLabel()
        self.label.setObjectName("status")
        self.label.setTextFormat(Qt.PlainText)
        row.addWidget(self.label, 1)
        self.label.hide()
        self.mic = self.button(row, "mic", "Start or mute voice (Ctrl+D)", self.voice)
        self.resume = self.button(row, "resume", "Continue from the current screen", self.continue_task)
        self.resume.hide()
        self.send_button = self.button(row, "submit", "Send request", self.submit)
        self.send_button.hide()
        self.field.textChanged.connect(self.draft_changed)
        self.stop_button = self.button(row, "stop", "Stop task and microphone", self.stop)
        self.stop_button.setObjectName("stop")
        self.stop_button.hide()
        self.fold = QTimer(self)
        self.fold.setSingleShot(True)
        self.fold.timeout.connect(self.collapse)
        self.tray = QSystemTrayIcon(self.windowIcon(), self)
        self.tray.setToolTip("Voice Station")
        self.tray.activated.connect(lambda reason: self.reveal() if reason == QSystemTrayIcon.Trigger else None)
        tray_menu = QMenu(self)
        tray_menu.addAction("Open Voice Station", self.reveal)
        tray_menu.addAction("Settings…", self.configure)
        tray_menu.addAction("Stop", self.stop)
        tray_menu.addAction("Quit", QApplication.quit)
        self.tray.setContextMenu(tray_menu)
        if QSystemTrayIcon.isSystemTrayAvailable():
            self.tray.show()
        QShortcut(QKeySequence("Ctrl+D"), self, activated=self.voice)
        QShortcut(QKeySequence("Ctrl+Shift+Space"), self, activated=self.reveal)
        self.place(False)
        if os.name == "nt" and not self.fake:
            self.install_shortcut()

    def install_shortcut(self):
        # Use a reserved hotkey rather than observing all keyboard input.
        import ctypes
        from ctypes import wintypes

        api = ctypes.windll.user32
        handle = wintypes.HWND(int(self.winId()))
        # MOD_NOREPEAT | MOD_CONTROL | MOD_SHIFT, VK_SPACE
        if api.RegisterHotKey(handle, 1, 0x4006, 0x20):
            QApplication.instance().aboutToQuit.connect(lambda: api.UnregisterHotKey(handle, 1))
        else:
            self.setToolTip("Ctrl+Shift+Space is in use. Open Voice Station from the tray.")

    def nativeEvent(self, event_type, message):
        if os.name == "nt" and not self.fake:
            from ctypes import wintypes

            event = wintypes.MSG.from_address(int(message))
            if event.message == 0x0312 and event.wParam == 1:  # WM_HOTKEY
                if self.isVisible() and self.tray.isVisible():
                    self.hide()
                else:
                    self.reveal()
                return True, 0
        return super().nativeEvent(event_type, message)

    def draft_changed(self, text):
        self.send_button.setVisible(bool(text.strip()))
        self.resume.setVisible(self.taken_over and not text.strip())

    def button(self, row, symbol, label, action):
        button = BarControl(symbol)
        button.setFixedSize(29, 29)
        button.setAccessibleName(label)
        button.setToolTip(label)
        button.setFocusPolicy(Qt.NoFocus)
        button.clicked.connect(action)
        row.addWidget(button)
        return button

    def place(self, folded):
        screen = self.screen().availableGeometry()
        width, height = (201, 40) if folded else (330, 48)
        x = [screen.left() + 12, screen.center().x() - width // 2, screen.right() - width - 12][self.anchor]
        self.setFixedSize(width, height)
        self.move(x, screen.top() + 10)

    def paintEvent(self, event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.Antialiasing)
        tint = QLinearGradient(0, 0, 0, self.height())
        tint.setColorAt(0, QColor("#ed365675" if self.stream else "#ed394b55"))
        tint.setColorAt(1, QColor("#ed484e7a" if self.stream else "#ed46484f"))
        painter.setBrush(tint)
        painter.setPen(QPen(QColor(220, 236, 250, 140), 1.3))
        r = self.height() / 2
        painter.drawRoundedRect(self.rect().adjusted(1, 1, -1, -1), r, r)
        if not self.label.isHidden():
            draw_halo(painter, QPointF(21, r), 25)

    def keyPressEvent(self, event):
        if event.key() == Qt.Key_Escape and not event.isAutoRepeat():
            now = time.monotonic()
            if now - self.last_escape <= 1:
                self.stop()
            self.last_escape = now
        else:
            super().keyPressEvent(event)

    def mousePressEvent(self, event):
        if event.button() == Qt.LeftButton:
            self.drag_origin = event.globalPosition().toPoint() - self.pos()

    def mouseMoveEvent(self, event):
        if self.drag_origin is not None:
            self.move(event.globalPosition().toPoint() - self.drag_origin)

    def mouseReleaseEvent(self, event):
        if self.drag_origin is not None:
            frame = self.screen().availableGeometry()
            self.anchor = max(0, min(2, int((self.geometry().center().x() - frame.x()) * 3 / frame.width())))
            self.settings.setValue("position", self.anchor)
            self.drag_origin = None
            self.place(not self.label.isHidden())

    def enterEvent(self, event):
        self.expand()

    def leaveEvent(self, event):
        if self.ready and not self.taken_over and not self.field.text():
            self.fold.start(1600)

    def expand(self):
        self.fold.stop()
        self.label.hide()
        self.field.show()
        self.options.show()
        self.draft_changed(self.field.text())
        self.mic.show()
        self.place(False)

    def reveal(self):
        self.expand()
        self.show()
        self.raise_()
        self.activateWindow()
        self.field.setFocus()

    def collapse(self):
        if not self.ready or self.field.text() or self.underMouse() or self.settings.value("focus", False, type=bool):
            return
        self.field.hide()
        self.options.hide()
        self.resume.hide()
        self.mic.hide()
        self.label.show()
        self.place(True)

    def message(self, text):
        self.status = text
        self.setToolTip(text)
        self.label.setText(self.label.fontMetrics().elidedText(text, Qt.ElideRight, 116))
        self.field.setPlaceholderText(text)
        self.update()

    def continue_task(self):
        if self.taken_over and self.ready:
            if not self.field.text().strip():
                self.field.setText("Continue the interrupted request. Check the current screen first.")
            self.submit()

    def details(self):
        dialog = QDialog(self)
        dialog.setWindowTitle("Voice Station • This session")
        view = QPlainTextEdit(dialog)
        view.setReadOnly(True)
        view.setPlainText("\n\n".join(self.recent) or self.status)
        view.setMinimumSize(420, 290)
        layout = QVBoxLayout(dialog)
        layout.addWidget(view)
        close = QDialogButtonBox(QDialogButtonBox.Close)
        close.rejected.connect(dialog.reject)
        layout.addWidget(close)
        dialog.exec()

    def menu(self):
        menu = QMenu(self)
        menu.addAction("Session details", self.details)
        menu.addAction("Settings…", self.configure)
        menu.addAction("Clear annotations", self.clear_marks)
        if self.live:
            entry = menu.addAction(f"Live usage · {self.tokens:,} tokens" if self.tokens else "Live session")
            entry.setEnabled(False)
        if self.live:
            menu.addAction("End live conversation", self.end_live)
        if self.tray.isVisible():
            menu.addAction("Minimise", self.hide)
        menu.addAction("Quit", QApplication.quit)
        menu.exec(self.options.mapToGlobal(self.options.rect().bottomLeft()))

    def configure(self):
        if self.client or self.brain:
            self.message("Stop before changing settings")
            return
        dialog = QDialog(self)
        dialog.setStyleSheet("QWidget { color: palette(text); background: palette(window); }")
        dialog.setWindowTitle("Voice Station settings")
        layout = QVBoxLayout(dialog)
        form = QFormLayout()
        layout.addLayout(form)

        def choice(name, key, values):
            picker = QComboBox()
            picker.addItems(values)
            picker.setCurrentText(self.settings.value(key, values[0]))
            form.addRow(name, picker)
            return picker

        mode = choice("Control mode", "mode", ["dry-run", "guide", "background", "drive"])
        private = QLineEdit(self.settings.value("private", ""))
        private.setPlaceholderText("Leave blank for the whole screen")
        form.addRow("Private app", private)
        speed = choice("Action speed", "speed", ["Balanced", "Deliberate", "Fast"])
        provider = choice("Voice model", "provider", ["openai-realtime:gpt-realtime-2.1", "gemini-live:gemini-live-1", LOCAL_VOICE])
        listen = choice("Microphone mode", "listen", ["Live", "One request", "Wake phrase", "Open mic"])
        wake = QLineEdit(self.settings.value("wake", DEFAULT_WAKE_PHRASE))
        wake.setMaxLength(128)
        form.addRow("Wake phrase", wake)
        spoken = QCheckBox("Play hosted Live voice replies")
        spoken.setChecked(self.settings.value("spoken", True, type=bool))
        form.addRow(spoken)
        fast = QCheckBox("Fast responses")
        fast.setToolTip("Shorten the pause for Local Live or keep hosted screen updates at active speed.")
        fast.setChecked(self.settings.value("fast", False, type=bool))
        form.addRow(fast)
        focus = QCheckBox("Keep the field open after sending")
        focus.setChecked(self.settings.value("focus", False, type=bool))
        form.addRow(focus)
        instructions = QPlainTextEdit(self.settings.value("instructions", ""))
        instructions.setPlaceholderText("For example, use the desktop mail app")
        form.addRow("Custom instructions", instructions)
        buttons = QDialogButtonBox(QDialogButtonBox.Save | QDialogButtonBox.Cancel)
        buttons.accepted.connect(dialog.accept)
        buttons.rejected.connect(dialog.reject)
        layout.addWidget(buttons)
        if dialog.exec():
            for key, widget in (("speed", speed), ("provider", provider), ("mode", mode)):
                self.settings.setValue(key, widget.currentText())
            self.settings.setValue("private", private.text().strip())
            self.settings.setValue("listen", listen.currentText())
            self.settings.setValue("wake", wake.text().strip() or DEFAULT_WAKE_PHRASE)
            self.settings.setValue("spoken", spoken.isChecked())
            self.settings.setValue("fast", fast.isChecked())
            self.settings.setValue("focus", focus.isChecked())
            self.settings.setValue("instructions", instructions.toPlainText()[:2000])

    def send(self, op, **args):
        if self.client and self.client.state() == QProcess.Running:
            self.client.write((json.dumps({"op": op, **args}) + "\n").encode())

    def process(self, command, args, handler, environment):
        process = QProcess(self)
        process.setProcessEnvironment(environment)
        process.setProgram(command)
        process.setArguments(args)

        def read():
            while process.canReadLine() and process in (self.client, self.brain):
                try:
                    event = json.loads(bytes(process.readLine()))
                except ValueError:
                    continue
                handler(event)

        def ended(*_):
            if process in (self.client, self.brain):
                error = bytes(process.readAllStandardError()).decode(errors="replace").strip()
                if not error and process.error() == QProcess.FailedToStart:
                    error = f"Cannot start {Path(process.program()).name}. Check installation."
                self.stop()
                if error:
                    self.message(error.splitlines()[-1])

        process.readyReadStandardOutput.connect(read)
        process.finished.connect(ended)
        process.errorOccurred.connect(lambda _: ended() if process.state() == QProcess.NotRunning else None)
        return process

    def connect_session(self):
        if self.brain:
            return
        mode = "dry-run" if self.fake else self.settings.value("mode", "dry-run")
        private = "" if self.fake else self.settings.value("private", "")
        if mode == "background" and not private:
            self.message("Select a private app first")
            self.pending_mic = False
            return
        self.stop_button.show()
        self.message("Connecting…")
        environment = QProcessEnvironment.systemEnvironment()
        environment.insert("VOICE_STATION_OWNER_TOKEN", secrets.token_hex(32))
        environment.insert("VOICE_STATION_EXIT_WITH_APP", "1")
        args = ["-m", "voice_station", "serve", "--port", "0", "--only-named-hosted"]
        if self.fake:
            args += ["--provider", "fake:scripted", "--decider", "local", "--stt", "off"]

        elif self.use_local_voice():
            try:
                args += local_live_arguments()
            except (OSError, ValueError) as exc:
                self.stop()
                self.message(str(exc))
                return

        def launch(event):
            if event.get("event") != "ready" or self.client:
                return
            url = event["ws_url"]
            environment.insert("VOICE_STATION_OWNER_BRAIN", url)
            flags = ["--brain", url, "--desktop", "--mode", mode]
            if private:
                flags += ["--private", private]
            if self.fake:
                flags += ["--fake"]
            self.client = self.process(executable(self.platform), flags, self.event_received, environment)
            self.client.start()

        self.brain = self.process(sys.executable, args, launch, environment)
        self.brain.start()

    def approve(self, text, timeout=None):
        box = QMessageBox(QMessageBox.Question, "Voice Station", text, QMessageBox.Yes | QMessageBox.No, self)
        box.setTextFormat(Qt.PlainText)
        box.setDefaultButton(QMessageBox.No)
        timer = QTimer(box)
        if timeout is not None:
            timer.setSingleShot(True)
            timer.timeout.connect(box.reject)
            timer.start(max(1, int(timeout * 1000)))
        self.prompt = box
        approved = box.exec() == QMessageBox.Yes
        self.prompt = None
        box.deleteLater()
        return approved

    def clear_marks(self):
        for layer in self.layers:
            layer.clear()

    def event_received(self, event):
        kind = event.get("type")
        data = event.get("data", {})
        if kind == "takeover":
            self.playback.interrupt()
            self.taken_over = True
            self.expand()
            self.message("You took over")
        elif kind == "voice" and self.live and not self.output_failed and not self.fake:
            try:
                self.playback.feed(data["samples"])
            except (ImportError, OSError, RuntimeError, ValueError):
                self.playback.close()
                self.output_failed = True
                self.message("Audio unavailable · captions on")
        elif kind == "live.activity" and data.get("interrupted"):
            self.playback.interrupt()
        elif kind == "drive_consent":
            if self.approve("Allow keyboard and mouse control for this session? Press Esc twice to stop."):
                self.send("allow_drive")
            else:
                self.stop()
        elif kind == "disclosure":
            target = self.settings.value("private", "") or "your whole screen"
            if not self.fake and not self.approve(
                f"Share {target} and your requests until you press Stop?\n\n{event['details']}\n\nMode: {event['mode']}"
            ):
                self.stop()
                return
            delay = {"Deliberate": 550, "Balanced": 140, "Fast": 0}
            self.send(
                "accept",
                instructions=self.settings.value("instructions", ""),
                gap_ms=delay[self.settings.value("speed", "Balanced")],
            )
        elif kind == "ready":
            self.ready = True
            self.message("Screen connected")
            if self.pending_mic:
                self.voice()
            elif self.field.text().strip():
                self.submit()
        elif kind == "annotation":
            if data["kind"] == "answer":
                self.message(data["args"]["text"])
            if not self.layers:
                self.layers = [AnnotationLayer(screen) for screen in QApplication.screens()]
            for layer in self.layers:
                layer.add(data)
        elif kind == "live.state":
            if "tokens" in data:
                self.tokens = data["tokens"]
                return
            self.starting_live = False
            self.live = bool(data.get("on"))
            if self.live and self.pending_mic:
                self.start_mic()
            elif not self.live:
                self.playback.close()
                self.mute()
                self.message(data.get("error") or "Screen connected")
        elif kind == "confirm.request":
            answer = self.approve(data["summary"], data.get("countdown_s", 15))
            self.send("confirm", id=data["confirm_id"], approved=answer)
        elif kind in ("live.transcript", "voice.transcript", "say"):
            self.message(data["text"])
            if data.get("final", True):
                self.recent = self.recent[-49:] + [data["text"][:3000]]
        elif kind == "computer.label.updated":
            if self.taken_over:
                return
            label = data["label"]
            if label == "Listening" and not self.stream:
                label = "Muted · type a follow-up" if self.live else "Screen connected"
            self.message(data.get("detail") or label)
        elif kind == "task.updated":
            self.message(data.get("title") if data["state"] == "active" else data["state"].capitalize())
        elif kind == "error":
            self.message(data["message"])
        elif kind == "stopped":
            self.stop()

    def submit(self):
        text = self.field.text().strip()
        if not text:
            return
        if not self.ready:
            self.connect_session()
            return
        self.playback.interrupt()
        self.taken_over = False
        self.resume.hide()
        self.recent = self.recent[-49:] + ["You · " + text[:3000]]
        self.send("text", text=text)
        self.field.clear()
        self.message("Working…")
        self.fold.start(1600)

    def use_local_voice(self):
        return not self.fake and self.settings.value("listen", "Live") == "Live" and (
            self.settings.value("provider", "") == LOCAL_VOICE
        )

    def voice(self):
        if self.starting_live:
            return
        if self.stream:
            self.mute()
            self.message("Muted · type a follow-up" if self.live else "Screen connected")
            self.expand()
            return
        self.pending_mic = True
        if not self.ready:
            self.connect_session()
            return
        if self.live:
            self.start_mic()
            return
        listen = "Live" if self.fake else self.settings.value("listen", "Live")
        if listen != "Live":
            if not self.approve(f"Send audio to the configured speech recognizer in {listen} mode until you mute?"):
                self.pending_mic = False
                return
            self.start_mic()
            return
        provider = "fake:fixture" if self.fake else self.settings.value("provider", "openai-realtime:gpt-realtime-2.1")
        if self.use_local_voice():
            provider = "local-live:planner"
            prompt = "Use the configured local speech recognizer and screen planner until you mute? Replies appear as text."
        else:
            prompt = f"Send live screen updates and microphone audio to {provider}?"
        if not self.fake and not self.approve(prompt):
            self.pending_mic = False
            return
        self.message("Starting voice…")
        self.output_failed = False
        self.starting_live = True
        self.send(
            "live",
            provider=provider,
            responsive=self.settings.value("fast", False, type=bool),
            speak=self.settings.value("spoken", True, type=bool),
        )

    def start_mic(self):
        self.pending_mic = False
        if self.fake:
            return
        try:
            generation = self.generation
            self.stream = audio_stream("input", lambda data, *_: self.audio.emit(generation, bytes(data)), 960)
        except (ImportError, OSError, RuntimeError, ValueError):
            self.end_live()
            self.message("Check microphone access")
            return
        self.mic.level = 0.0
        self.mic.update()
        self.tray.setToolTip("Voice Station · Microphone on")
        if not self.live:
            mode = {"One request": "push_to_talk", "Wake phrase": "wake_phrase", "Open mic": "open_mic"}
            selected = mode[self.settings.value("listen", "One request")]
            phrase = self.settings.value("wake", DEFAULT_WAKE_PHRASE)
            self.send("listen", mode=selected, phrase=phrase)
            self.recording = True
            self.message({"wake_phrase": phrase, "open_mic": "Listening", "push_to_talk": "Tap mic to send"}[selected])
        else:
            if self.use_local_voice():
                self.send("mute_live", muted=False)
            self.message("Listening")
        self.fold.start(1600)

    def chunk(self, generation, data):
        if self.stream and self.generation == generation and self.client and self.client.bytesToWrite() < 48000:
            samples = array.array("h", data)
            rms = math.sqrt(sum(x * x for x in samples) / max(1, len(samples)))
            self.mic.level = min(1.0, math.sqrt(rms / 2400))
            self.mic.update()
            self.send("audio", samples=samples.tolist())

    def mute(self):
        self.pending_mic = False
        self.generation += 1
        if self.stream:
            if self.live and self.use_local_voice():
                self.send("mute_live", muted=True)
            stream, self.stream = self.stream, None
            with suppress(RuntimeError, OSError):
                stream.close()
        if self.recording:
            self.recording = False
            self.send("finish_speech")
        self.mic.level = None
        self.tray.setToolTip("Voice Station")
        self.mic.update()
        self.update()

    def end_live(self):
        self.mute()
        self.playback.close()
        if self.live:
            self.send("end_live")
        self.live = False

    def stop(self):
        # Never submit the last recording as a request when stopping.
        self.recording = self.starting_live = self.taken_over = False
        if self.prompt:
            self.prompt.reject()
        self.recent.clear()
        self.playback.close()
        self.mute()
        self.clear_marks()
        self.tokens = 0
        self.send("stop")
        self.ready = self.live = False
        client, brain = self.client, self.brain
        self.client = self.brain = None
        for process in (client, brain):
            if process:
                process.closeWriteChannel()
                if not process.waitForFinished(750):
                    process.kill()
                    process.waitForFinished(500)
                process.deleteLater()
        self.expand()
        self.stop_button.hide()
        self.message("Control computer")


def main():
    parser = argparse.ArgumentParser(description="Voice Station desktop controls")
    parser.add_argument("--fake", action="store_true", help="fixture devices and scripted model only")
    args = parser.parse_args()
    app = QApplication([sys.argv[0]])
    window = Controls("windows" if os.name == "nt" else "linux", fake=args.fake)
    app.aboutToQuit.connect(window.stop)
    window.reveal()
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
