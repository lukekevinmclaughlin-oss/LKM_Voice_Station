"""Off-screen rendering and two native fixture clients. No real capture, keys or microphone."""

import importlib.util
import os
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
pytestmark = pytest.mark.skipif(importlib.util.find_spec("PySide6") is None, reason="optional desktop controls")


@pytest.mark.parametrize("client", ["windows", "linux"])
def test_desktop_session(client, tmp_path):
    exe = f"voice-station-{client}" + (".exe" if os.name == "nt" else "")
    if not any((ROOT / "clients" / "target" / build / exe).is_file() for build in ("debug", "release")):
        pytest.skip("build the native client with cargo first")
    script = """
import sys
from PySide6.QtWidgets import QApplication
from PySide6.QtCore import QTimer
from voice_station.desktop import Controls

app = QApplication([])
win = Controls(sys.argv[1], fake=True)
win.reveal()
def process(event):
    win.event_received_original(event)
    data = event.get("data", {})
    if event["type"] == "task.updated" and data["state"] == "done":
        QTimer.singleShot(100, win.voice)
    if event["type"] == "live.state" and data.get("on") and "tokens" not in data:
        win.field.setText("Thanks")
        win.submit()
    if event["type"] == "live.transcript" and data.get("final") and data.get("text") == "ok":
        assert win.stream is None
        QTimer.singleShot(10, app.quit)

win.event_received_original = win.event_received
win.event_received = process
win.event_received({"type": "annotation", "data": {"kind":"arrow", "frame":[640,480],
    "region":[0,0,640,480],"args":{"x1":30, "y1":20, "x2":100, "y2":60}}})
assert win.layers[0].grab().toImage().pixelColor(30, 20).alpha() > 0
win.clear_marks()
win.event_received({"type": "takeover"})
assert win.taken_over and not win.resume.isHidden()
win.field.setText("show me a dry run")
assert win.send_button.isVisible() and win.resume.isHidden()
win.send_button.click()
QTimer.singleShot(15000, lambda: app.exit(3))
app.aboutToQuit.connect(win.stop)
result = app.exec()
assert not win.ready and not win.client and not win.brain
sys.exit(result)
"""
    env = dict(os.environ, QT_QPA_PLATFORM="offscreen", VOICE_STATION_DATA_DIR=str(tmp_path))
    subprocess.run([sys.executable, "-c", script, client], check=True, env=env, timeout=30, cwd=ROOT)


def test_playback_interrupt_and_close(monkeypatch):
    from voice_station import desktop

    class Speaker:
        aborted = closed = False

        def abort(self):
            self.aborted = True

        def close(self):
            self.closed = True

    speaker = Speaker()
    monkeypatch.setattr(desktop, "audio_stream", lambda *args: speaker)
    output = desktop.VoiceOutput()
    output.feed([3, -1, 25])
    frame = bytearray(4)
    output.pull(frame, 2)
    assert frame == b"\x03\x00\xff\xff"
    output.interrupt()
    output.pull(frame, 2)
    assert frame == bytes(4)
    output.feed([42])
    output.pull(frame, 2)
    assert frame == b"\x2a\x00\x00\x00"
    output.close()
    assert speaker.aborted and speaker.closed


def test_local_live_checks_desktop_config_before_capture(monkeypatch):
    from voice_station import config
    from voice_station.audio import local_speech
    from voice_station.desktop import local_live_arguments

    cfg = config.Config(provider="openai:hosted")
    monkeypatch.setattr(config, "load_config", lambda: cfg)
    with pytest.raises(ValueError, match="loopback"):
        local_live_arguments()
    cfg.provider = "lmstudio:vision"
    monkeypatch.setattr(local_speech, "downloaded", lambda: None)
    with pytest.raises(ValueError, match="speech model"):
        local_live_arguments()
    cfg.stt = "whisper-local"
    assert local_live_arguments() == ["--provider", "lmstudio:vision", "--decider", "local", "--stt", "whisper-local"]
    cfg.base_urls["lmstudio"] = "https://remote.example/v1"
    with pytest.raises(ValueError, match="loopback"):
        local_live_arguments()


def test_window_and_tray_share_the_halo_icon(tmp_path):
    program = """
from voice_station.desktop import Controls, QApplication
app = QApplication([])
controls = Controls("linux", fake=True)
assert controls.windowIcon().cacheKey() == controls.tray.icon().cacheKey()
for size in (16, 20, 24, 32, 48, 64, 128, 256):
    image = controls.windowIcon().pixmap(size, size).toImage()
    center = image.width() // 2
    for x in (center, round(center * 0.28), int(center * 1.72)):
        color = image.pixelColor(x, center)
        assert color.alpha() > 200 and color.blue() > color.red() + 70
    assert image.pixelColor(int(center * 0.55), center).alpha() < 50
controls.stop()
"""
    env = dict(os.environ, QT_QPA_PLATFORM="offscreen", VOICE_STATION_DATA_DIR=str(tmp_path))
    subprocess.run([sys.executable, "-c", program], check=True, env=env, timeout=30)
