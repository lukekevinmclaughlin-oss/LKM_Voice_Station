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


def test_long_speech_replay_matches_swift_and_rejects_bad_audio(tmp_path):
    fixtures = runpy.run_path(str(SCRIPTS / "live_speech_fixtures.py"))
    swift = (SCRIPTS.parent / "app/Sources/VoiceStationApp/LocalLiveBenchmark.swift").read_text(encoding="utf-8")
    questions = swift.split("private let questions = [", 1)[1].split("]", 1)[0]
    assert [line.strip().strip('"') for line in questions.split(",")] == list(fixtures["QUESTIONS"])
    projects = swift.split("private let practiceQuestions = [", 1)[1].split("]", 1)[0]
    assert [line.strip().strip('"') for line in projects.split(",") if line.strip()] == list(fixtures["PRACTICE_QUESTIONS"])
    assert len(set(fixtures["SPEAKERS"])) == 4
    with pytest.raises(FileExistsError):
        fixtures["generate"](tmp_path, tmp_path)
    tts = Mock()
    tts.generate.return_value = SimpleNamespace(sample_rate=24000, samples=[0.35, -0.5] * 500)
    clip = synthesize(tts, dict(text="test", speed=1, speaker=2))
    frame = len(clip).to_bytes(4, "big") + clip
    assert fixtures["decode"](frame * 24, 24) == [clip] * 24
    for invalid in [b"", frame[:-1], frame + b"x", b"\x00" * 4]:
        with pytest.raises(ValueError):
            fixtures["decode"](invalid, 1)


@pytest.mark.parametrize("compact", [False, True])
def test_voice_bundle_selects_one_verified_pack(monkeypatch, tmp_path, compact):
    import tarfile

    bundle = runpy.run_path(str(SCRIPTS / "bundle_voice.py"))
    stage = bundle["stage"]
    monkeypatch.setenv("VOICE_STATION_COMPACT_VOICE", "1" if compact else "0")
    monkeypatch.setitem(stage.__globals__, "WHEELS", [])
    pack = bundle["COMPACT_ARCHIVE"] if compact else bundle["ASSETS"][0]
    root = bundle["COMPACT_MODEL"] if compact else bundle["MODEL"]
    deps = bundle["ASSETS"][1:]
    archive = tmp_path / "voice.tar.bz2"
    license_file = tmp_path / "license"
    license_file.write_text("fixture")
    fetch_stub = Mock(side_effect=lambda cache, url, digest: archive if (url, digest) == pack else license_file)
    monkeypatch.setitem(stage.__globals__, "fetch", fetch_stub)

    def write_pack(names):
        with tarfile.open(archive, "w:bz2") as tar:
            for name in names:
                item = tarfile.TarInfo(f"{root}/{name}")
                item.size = len(name)
                tar.addfile(item, io.BytesIO(name.encode()))

    common = ["tokens.txt", "LICENSE", "voices.bin", "espeak-ng-data/en"]
    write_pack([*common, "model.int8.onnx", "model.onnx"])
    stage(tmp_path, tmp_path)
    assert [c.args[1:] for c in fetch_stub.call_args_list] == [pack, *deps]
    target = tmp_path / "kokoro"
    assert (target / "model.onnx").read_text() == ("model.int8.onnx" if compact else "model.onnx")
    assert not (target / "model.int8.onnx").exists()
    assert pack[1] in (target / "SOURCES.txt").read_text()
    write_pack(common)
    with pytest.raises(ValueError, match="Incomplete voice archive"):
        stage(tmp_path, tmp_path)
