"""Offline checks for the macOS speech worker. No model or audio device needed."""

import hashlib
import io
import runpy
import wave
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock

import pytest

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
synthesize = runpy.run_path(str(SCRIPTS / "voice_worker.py"))["synthesize"]
fetch = runpy.run_path(str(SCRIPTS / "bundle_voice.py"))["fetch"]


def test_response_audio_and_request_validation():
    tts = Mock()
    tts.generate.return_value = SimpleNamespace(sample_rate=24000, samples=[0.35, -0.5] * 500)
    request = dict(text="The counter says 762.", speed=1, speaker=3)
    with wave.open(io.BytesIO(synthesize(tts, request)), "rb") as wav:
        assert wav.getframerate() == 24000 and wav.getsampwidth() == 2 and wav.getnchannels() == 1
        assert wav.getnframes() == 1000 and any(wav.readframes(1000))
    tts.generate.assert_called_once_with(request["text"], sid=3, speed=1)
    for invalid in [dict(text=""), dict(text="x" * 401), dict(speed=float("nan")), dict(speaker=True), dict(speaker=98)]:
        with pytest.raises(ValueError):
            synthesize(tts, request | invalid)
    assert tts.generate.call_count == 1
    tts.generate.return_value = SimpleNamespace(sample_rate=24000, samples=[0.0] * 500)
    with pytest.raises(ValueError):
        synthesize(tts, request)


def test_offline_voice_assets_are_verified_even_when_cached(tmp_path):
    asset = tmp_path / "voice.whl"
    url = "https://example.invalid/voice.whl"
    asset.write_bytes(b"fixture")
    expected = hashlib.sha256(b"fixture").hexdigest()
    assert fetch(tmp_path, url, expected) == asset
    asset.write_bytes(b"incomplete")
    with pytest.raises(ValueError, match="hash mismatch"):
        fetch(tmp_path, url, expected)
    assert not asset.exists()
