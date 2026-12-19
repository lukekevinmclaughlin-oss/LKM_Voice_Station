"""Tests for Voice Station v1 server, hands-free voice, auto_allow and chat delegation."""

from __future__ import annotations

import asyncio
import json
import math
import os
import struct
import subprocess
import sys
import tempfile
from io import BytesIO
from pathlib import Path

import pytest
from jsonschema import Draft202012Validator
from PIL import Image

from brain_host import as_brain_host

from voice_station.audio.utterance import DEFAULT_WAKE_PHRASE, match_wake_phrase, spoken_confirmation
from voice_station.brain.prompt import system_prompt
from voice_station.commands import MAX_CHAT_CHARS, Command, Rejected, parse_line
from voice_station.config import Config
from voice_station.decide.base import Answer
from voice_station.decide.fake import FakeDecider
from voice_station.providers.fake import FakeProvider
from voice_station.safety.gate import SafetyGate
from voice_station.server import socket_path
from voice_station.server.dispatch import WireGate
from voice_station.server.session import HEADER, Session

ROOT = Path(__file__).resolve().parents[1]
SPEC = json.loads((ROOT / "protocol" / "voice-station-protocol.v1.json").read_text(encoding="utf-8"))
VALIDATOR = Draft202012Validator(SPEC)


class FakeWS:
    """In-memory WebSocket recording every brain text event."""

    def __init__(self):
        self.events: list[dict] = []
        self.queue: asyncio.Queue = asyncio.Queue()

    async def send(self, msg):
        if isinstance(msg, str):
            ev = json.loads(msg)
            self.events.append(ev)
            await self.queue.put(ev)

    async def next_of(self, kind: str, timeout: float = 5.0) -> dict:
        async with asyncio.timeout(timeout):
            while True:
                ev = await self.queue.get()
                if ev["type"] == kind:
                    return ev


def _jpeg(w: int = 128, h: int = 96) -> bytes:
    buf = BytesIO()
    Image.new("RGB", (w, h), "white").save(buf, "JPEG")
    return buf.getvalue()


def _frame_bytes(seq: int = 1, ts: float = 0.1) -> bytes:
    return HEADER.pack(1, ts, seq) + _jpeg()


def _tone_pcm(duration_s: float, *, rate: int = 24000, amp: int = 8000, freq: float = 440.0) -> bytes:
    n = int(rate * duration_s)
    samples = [int(amp * math.sin(2.0 * math.pi * freq * i / rate)) for i in range(n)]
    return struct.pack(f"<{n}h", *samples)


def _silence_pcm(duration_s: float, *, rate: int = 24000) -> bytes:
    return b"\x00\x00" * int(rate * duration_s)


def _audio_frames(pcm: bytes, *, chunk_bytes: int = 1440, start_seq: int = 1) -> list[bytes]:
    out = []
    seq = start_seq
    for i in range(0, len(pcm), chunk_bytes):
        out.append(HEADER.pack(2, seq * 0.03, seq) + pcm[i : i + chunk_bytes])
        seq += 1
    return out


def _schema_errors(ev: dict) -> list[str]:
    return [f"{'/'.join(map(str, e.absolute_path))}: {e.message}" for e in VALIDATOR.iter_errors(ev)]


# ------------------------------------------------------------------ B: serve --port 0 & control socket
def test_serve_port_zero_ready_line_and_socket_path():
    """`voice-station serve --port 0` binds loopback, emits one flushed JSON ready line
    and puts the control socket in VOICE_STATION_DATA_DIR with the bound port."""
    with tempfile.TemporaryDirectory(prefix="vs_") as short_dir:
        data_dir = Path(short_dir) / "d"
        env = {
            **os.environ,
            "VOICE_STATION_DATA_DIR": str(data_dir),
            "VOICE_STATION_EXIT_WITH_APP": "1",
        }
        proc = subprocess.Popen(
            [
                sys.executable,
                "-m",
                "voice_station.cli",
                "serve",
                "--host",
                "127.0.0.1",
                "--port",
                "0",
                "--provider",
                "fake:demo",
                "--decider",
                "local",
            ],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=env,
        )
        ready = None
        listening_line = None
        lines = []
        try:
            assert proc.stdout is not None
            for line in proc.stdout:
                line = line.strip()
                lines.append(line)
                if line.startswith("{"):
                    parsed = json.loads(line)
                    if parsed.get("event") == "ready":
                        ready = parsed
                elif line.startswith("brain listening on "):
                    listening_line = line
                    break
            assert ready is not None, lines
            assert ready["event"] == "ready"
            assert ready["host"] == "127.0.0.1"
            port = ready["port"]
            assert isinstance(port, int) and port > 0
            assert ready["ws_url"] == f"ws://127.0.0.1:{port}/v1/session"
            sock = Path(ready["control_socket"])
            expected_name = f"control-{port}.json" if sys.platform == "win32" else f"control-{port}.sock"
            assert sock.name == expected_name
            assert sock.exists()
            if sys.platform != "win32" and len(os.fsencode(data_dir / expected_name)) <= 100:
                assert sock == data_dir / expected_name
                assert (data_dir.stat().st_mode & 0o777) == 0o700
            assert listening_line is not None
            assert ready["ws_url"] in listening_line
            assert ":0/" not in listening_line
            # Closing stdin triggers VOICE_STATION_EXIT_WITH_APP=1 cleanly: rc=0 and socket removed.
            assert proc.stdin is not None
            proc.stdin.close()
            proc.stdin = None
            rc = proc.wait(timeout=5)
            if sys.platform != "win32":
                assert rc == 0
                assert not sock.exists()
        finally:
            if proc.stdin:
                proc.stdin.close()
            if proc.poll() is None:
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.terminate()
                    proc.wait(timeout=5)


@pytest.mark.skipif(sys.platform == "win32", reason="unix socket path limit is POSIX only")
def test_socket_path_falls_back_when_data_dir_exceeds_limit(monkeypatch):
    with tempfile.TemporaryDirectory(prefix="vsh_") as short_home:
        monkeypatch.setenv("HOME", short_home)
        monkeypatch.delenv("VOICE_STATION_DATA_DIR", raising=False)
        long_data = Path(short_home) / ("a" * 45) / ("b" * 45)
        got = socket_path(43210, data_dir=long_data)
        expected = Path(short_home) / ".voice-station" / "run" / "control-43210.sock"
        assert got == expected
        assert (expected.parent.stat().st_mode & 0o777) == 0o700


def test_mcp_bridge_honours_control_socket_override_and_data_dir(monkeypatch):
    from voice_station.mcp import Bridge

    async def run():
        with tempfile.TemporaryDirectory(prefix="vsm_") as tmp:
            sock = Path(tmp) / "custom-control.sock"
            seen = []

            async def handle(reader, writer):
                req = json.loads((await reader.readline()).decode())
                seen.append(req)
                writer.write(json.dumps({"value": {"ok": True}}).encode() + b"\n")
                await writer.drain()
                writer.close()

            if sys.platform == "win32":
                pytest.skip("unix socket test")
            server = await asyncio.start_unix_server(handle, str(sock))
            async with server:
                monkeypatch.setenv("VOICE_STATION_CONTROL_SOCKET", str(sock))
                bridge = Bridge()
                assert await bridge.call("tasks") == {"ok": True}
                assert seen == [{"op": "tasks"}]

    asyncio.run(run())


# ------------------------------------------------------------------ C & D: wake matching
@pytest.mark.parametrize(
    "utterance,phrase,want_match,want_rem",
    [
        ("Station, open Safari", DEFAULT_WAKE_PHRASE, True, "open Safari"),
        ("STATION!", DEFAULT_WAKE_PHRASE, True, ""),
        ("stationary supplies", DEFAULT_WAKE_PHRASE, False, ""),
        ("workstation setup", DEFAULT_WAKE_PHRASE, False, ""),
        ("Hey Voice Station open Safari", "Hey Voice Station", True, "open Safari"),
        ("Hey, Voice Station! Open Safari.", "Hey Voice Station", True, "Open Safari."),
        ("hey voice-station, scroll down", "Hey Voice Station", True, "scroll down"),
        ("Hey VoiceStation, check mail", "Hey Voice Station", True, "check mail"),
        ("Um, hey voice station, open Notes", "Hey Voice Station", True, "open Notes"),
        ("Hey Voice Station", "Hey Voice Station", True, ""),
        ("Hey, voice-station!", "Hey Voice Station", True, ""),
        ("open Safari please", "Hey Voice Station", False, ""),
        ("Hey Omni, summarize this PR", "Hey Omni", True, "summarize this PR"),
        ("Well, hey omni! Run tests", "Hey Omni", True, "Run tests"),
        ("Hey Omni!", "Hey Omni", True, ""),
        ("Hey OmniHub open settings", "Hey Omni", False, ""),
        ("Computer, what's the time?", "Computer", True, "what's the time?"),
        ("Hey Jar-vis open notes", "Hey Jarvis", True, "open notes"),
    ],
)
def test_wake_phrase_matching_default_and_custom(utterance, phrase, want_match, want_rem):
    assert match_wake_phrase(utterance, phrase) == (want_match, want_rem)


# ------------------------------------------------------------------ E: auto_allow gate verdicts
def test_auto_allow_converts_all_confirms_including_close_and_return_in_chat_but_keeps_denies(monkeypatch):
    async def run():
        decider = FakeDecider({"risk": 1.0})
        as_brain_host(monkeypatch, "macos")

        # CLOSE_COMBOS: confirmations=False STILL confirms; auto_allow=True allows.
        cmd_close = parse_line("press cmd+q")
        g_off = SafetyGate(decider, live=False, confirmations=False, auto_allow=False, platform="macos")
        v_off = await g_off.finalize(cmd_close, await g_off.assess(cmd_close, None, "quit"))
        assert v_off.action == "confirm"

        g_auto = SafetyGate(decider, live=False, confirmations=True, auto_allow=True, platform="macos")
        v_auto = await g_auto.finalize(cmd_close, await g_auto.assess(cmd_close, None, "quit"))
        assert v_auto.action == "allow"
        assert "auto_allow" in v_auto.reason

        # Return in chat composer: confirm without auto_allow, allow with auto_allow.
        cmd_ret = parse_line("press return")
        chat_target = [{"role": "AXTextArea", "title": "Message #general"}]
        g_norm = SafetyGate(FakeDecider({"risk": 0.0}), live=False, auto_allow=False, platform="macos")
        assert (await g_norm.finalize(cmd_ret, await g_norm.assess(cmd_ret, None, "chat", targets=chat_target))).action == "confirm"
        g_ret_auto = SafetyGate(FakeDecider({"risk": 0.0}), live=False, auto_allow=True, platform="macos")
        assert (await g_ret_auto.finalize(cmd_ret, await g_ret_auto.assess(cmd_ret, None, "chat", targets=chat_target))).action == "allow"

        # High-risk click & delete combo: allowed under auto_allow.
        cmd_del = parse_line("press cmd+delete")
        assert (await g_auto.finalize(cmd_del, await g_auto.assess(cmd_del, None, "delete"))).action == "allow"

        # Deny rules MUST STAY DENY even when auto_allow=True!
        for dangerous in (
            'type "rm -rf ~"',
            'type "voice-station run --live --yes-live --text hi"',
        ):
            cmd_deny = parse_line(dangerous)
            v_deny = await g_auto.finalize(cmd_deny, await g_auto.assess(cmd_deny, None, "shell"))
            assert v_deny.action == "deny", (dangerous, v_deny)

        # Windows CLOSE_COMBOS
        as_brain_host(monkeypatch, "windows")
        cmd_win_close = parse_line("press alt+f4")
        g_win = SafetyGate(decider, live=False, auto_allow=True, platform="windows")
        assert (await g_win.finalize(cmd_win_close, await g_win.assess(cmd_win_close, None, "close"))).action == "allow"

    asyncio.run(run())


def test_auto_allow_owner_only_and_escape_nack_still_stops():
    async def run():
        cfg = Config(provider="fake:demo", decider="local")
        # Non-owner: auto_allow=True is ignored in session.create and session.config.
        ws1 = FakeWS()
        s1 = Session(cfg, ws1)
        s1.owner = False
        await s1.create({"modes": ["dry-run"], "mode": "dry-run", "auto_allow": True})
        assert s1.auto_allow is False
        await s1.receive(json.dumps({"type": "session.config", "data": {"auto_allow": True}}))
        assert s1.auto_allow is False
        assert WireGate(s1, FakeDecider({"risk": 1.0})).auto_allow is False

        # Owner: auto_allow=True is honoured, and Esc twice (nack) still stops.
        ws2 = FakeWS()
        s2 = Session(cfg, ws2)
        s2.owner = True
        await s2.create({"modes": ["dry-run", "background"], "mode": "background", "auto_allow": True})
        assert s2.auto_allow is True
        assert WireGate(s2, FakeDecider({"risk": 1.0})).auto_allow is True

        stopped = asyncio.Event()

        async def sleeper():
            try:
                await asyncio.sleep(60)
            except asyncio.CancelledError:
                stopped.set()
                raise

        s2.job = asyncio.create_task(sleeper())
        await asyncio.sleep(0)
        await s2.receive(json.dumps({"type": "computer.input.nack", "data": {"scope": "escape", "reason": "user"}}))
        assert stopped.is_set()
        assert s2.status == "Paused"

    asyncio.run(run())


# ------------------------------------------------------------------ C: session.create & session.config
def test_session_create_defaults_and_session_config():
    async def run():
        cfg = Config(provider="fake:demo", decider="local")
        ws = FakeWS()
        s = Session(cfg, ws)
        s.owner = True
        await s.create({"modes": ["dry-run"], "mode": "dry-run"})
        # Absent listen_mode defaults to push_to_talk for existing PTT clients.
        assert s.listen_mode == "push_to_talk"
        assert s.wake_phrase == SPEC["x-default-wake-phrase"] == "Station"
        assert s.auto_allow is False
        assert s.host_app is None
        assert s.supports_chat_delegate is False

        # Partial session.config updates only present fields.
        await s.receive(json.dumps({"type": "session.config", "data": {"listen_mode": "wake_phrase"}}))
        assert s.listen_mode == "wake_phrase"
        assert s.wake_phrase == SPEC["x-default-wake-phrase"] == "Station"

        await s.receive(
            json.dumps(
                {
                    "type": "session.config",
                    "data": {
                        "wake_phrase": "Hey Omni",
                        "auto_allow": True,
                        "host_app": {
                            "name": "OmniHub",
                            "bundle_id": "com.lkm.omnihub",
                            "supports_chat_delegate": True,
                        },
                    },
                }
            )
        )
        assert s.listen_mode == "wake_phrase"
        assert s.wake_phrase == "Hey Omni"
        assert s.auto_allow is True
        assert s.supports_chat_delegate is True
        assert s.host_app["name"] == "OmniHub"

        # Switching back to push_to_talk preserves PTT behaviour.
        await s.receive(json.dumps({"type": "session.config", "data": {"listen_mode": "push_to_talk", "auto_allow": False}}))
        assert s.listen_mode == "push_to_talk"
        assert s.auto_allow is False

        # Invalid field raises ValueError without mutating state.
        with pytest.raises(ValueError):
            await s.receive(json.dumps({"type": "session.config", "data": {"listen_mode": "bogus"}}))
        with pytest.raises(ValueError):
            await s.receive(json.dumps({"type": "session.config", "data": {"unknown_key": 1}}))
        assert s.listen_mode == "push_to_talk"

    asyncio.run(run())


# ------------------------------------------------------------------ F: chat command, prompt & round trip
def test_chat_command_grammar_and_prompt():
    cmd = parse_line('chat "Summarize the open PR"')
    assert isinstance(cmd, Command) and cmd.verb == "chat" and cmd.args == {"text": "Summarize the open PR"}
    assert parse_line("Chat with the user later") is None  # capitalized prose
    assert isinstance(parse_line('chat ""'), Rejected)
    assert isinstance(parse_line('chat "' + "x" * (MAX_CHAT_CHARS + 1) + '"'), Rejected)
    assert isinstance(parse_line('chat "' + "x" * MAX_CHAT_CHARS + '"'), Command)

    without = system_prompt(chat_delegate=False)
    assert 'chat "clear prompt"' not in without
    with_chat = system_prompt(chat_delegate=True, host_app_name="OmniHub")
    assert 'chat "clear prompt"' in with_chat
    assert "OmniHub" in with_chat
    assert "normal screen" in with_chat.lower()
    # Guide mode never exposes chat delegation.
    assert 'chat "clear prompt"' not in system_prompt(guide=True, chat_delegate=True, host_app_name="OmniHub")


def test_chat_delegate_round_trip_with_fake_ws(monkeypatch):
    async def run():
        seen_prompts: list[str] = []

        class RecordingFakeProvider(FakeProvider):
            async def stream(self, messages, images=(), max_tokens=600):
                seen_prompts.append(messages[1].content)
                async for ch in super().stream(messages, images=images, max_tokens=max_tokens):
                    yield ch

        provider = RecordingFakeProvider(
            script=[
                'chat "Summarize PR #42"\n',
                'say "The build passed with 3 new tests."\ndone "Summarized PR #42"\n',
            ]
        )
        cfg = Config(provider="openai:gpt-4o", decider="local")
        monkeypatch.setattr("voice_station.server.session.get_provider", lambda spec, c: provider)
        monkeypatch.setattr("voice_station.server.session.Session.require_key", lambda self, spec: None)

        ws = FakeWS()
        s = Session(cfg, ws)
        s.owner = True
        await s.create(
            {
                "modes": ["dry-run", "background"],
                "mode": "background",
                "host_app": {"name": "OmniHub", "bundle_id": "com.lkm.omnihub", "supports_chat_delegate": True},
            }
        )
        s.media(_frame_bytes(1))
        await s.start("Ask chat to summarize PR 42", user=True)

        delegated = await ws.next_of("host.chat.delegate")
        assert _schema_errors(delegated) == []
        assert delegated["data"]["prompt"] == "Summarize PR #42"
        call_id = delegated["data"]["call_id"]

        # No safety-gate or computer.commands events were posted for `chat`.
        before_reply_types = [e["type"] for e in ws.events]
        assert "computer.safety.started" not in before_reply_types
        assert "computer.commands" not in before_reply_types

        # Host replies with host.chat.result.
        await s.receive(
            json.dumps(
                {
                    "type": "host.chat.result",
                    "data": {"call_id": call_id, "ok": True, "reply": "The build passed with 3 new tests.", "error": None},
                }
            )
        )
        # Turn 2 emits `say` and `done` (which go through WireSink/computer.commands or say).
        # Acknowledge computer.commands for say and done so the task finishes cleanly.
        while s.job and not s.job.done():
            try:
                ev = await asyncio.wait_for(ws.queue.get(), timeout=2.0)
            except TimeoutError:
                break
            if ev["type"] == "computer.commands":
                cmd_id = ev["data"]["cmds"][0]["cmd_id"]
                await s.receive(
                    json.dumps(
                        {
                            "type": "computer.command.results",
                            "data": {"results": [{"cmd_id": cmd_id, "ok": True}]},
                        }
                    )
                )
        await asyncio.wait_for(s.job, 5.0)
        assert len(seen_prompts) == 2
        assert "The build passed with 3 new tests." in seen_prompts[1]
        says = [e["data"]["text"] for e in ws.events if e["type"] == "say"]
        assert "The build passed with 3 new tests." in says
        for ev in ws.events:
            assert _schema_errors(ev) == [], (ev["type"], _schema_errors(ev))

    asyncio.run(run())


def test_chat_delegate_dry_run_and_unsupported_host(monkeypatch):
    async def run_acking(s: Session, ws: FakeWS, task: asyncio.Task):
        while not task.done():
            try:
                ev = await asyncio.wait_for(ws.queue.get(), timeout=1.0)
            except TimeoutError:
                break
            if ev["type"] == "computer.commands":
                cmd_id = ev["data"]["cmds"][0]["cmd_id"]
                await s.receive(
                    json.dumps(
                        {
                            "type": "computer.command.results",
                            "data": {"results": [{"cmd_id": cmd_id, "ok": True}]},
                        }
                    )
                )
        return await asyncio.wait_for(task, 5.0)

    async def run():
        # 1. Dry-run reports "would ask the chat" without emitting host.chat.delegate.
        provider_dry = FakeProvider(script=['chat "Hello host"\ndone "checked"\n'])
        cfg = Config(provider="openai:gpt-4o", decider="local")
        monkeypatch.setattr("voice_station.server.session.get_provider", lambda spec, c: provider_dry)
        monkeypatch.setattr("voice_station.server.session.Session.require_key", lambda self, spec: None)

        ws = FakeWS()
        s = Session(cfg, ws)
        await s.create(
            {
                "modes": ["dry-run"],
                "mode": "dry-run",
                "host_app": {"name": "OmniHub", "supports_chat_delegate": True},
            }
        )
        s.media(_frame_bytes(1))
        b = s.brain(planning=True)
        res = await run_acking(s, ws, asyncio.create_task(b.run("Ask chat")))
        assert res.status == "done"
        assert any("would ask the chat" in c for c in b.confirmed)
        assert not any(e["type"] == "host.chat.delegate" for e in ws.events)

        # 2. Unsupported host refuses `chat` without emitting host.chat.delegate.
        provider_no = FakeProvider(script=['chat "Hello host"\ndone "fallback"\n'])
        monkeypatch.setattr("voice_station.server.session.get_provider", lambda spec, c: provider_no)
        ws2 = FakeWS()
        s2 = Session(cfg, ws2)
        await s2.create({"modes": ["dry-run", "background"], "mode": "background"})
        s2.media(_frame_bytes(1))
        b2 = s2.brain(planning=True)
        await run_acking(s2, ws2, asyncio.create_task(b2.run("Ask chat without support")))
        assert any("refused" in c for c in b2.confirmed)
        assert not any(e["type"] == "host.chat.delegate" for e in ws2.events)

        # 3. Error result from host chat flows back as planner feedback.
        seen_err_prompts: list[str] = []

        class RecordingErrProvider(FakeProvider):
            async def stream(self, messages, images=(), max_tokens=600):
                seen_err_prompts.append(messages[1].content)
                async for ch in super().stream(messages, images=images, max_tokens=max_tokens):
                    yield ch

        provider_err = RecordingErrProvider(
            script=['chat "Ask broken chat"\n', 'say "No chat model is connected."\ndone "reported error"\n']
        )
        monkeypatch.setattr("voice_station.server.session.get_provider", lambda spec, c: provider_err)
        ws3 = FakeWS()
        s3 = Session(cfg, ws3)
        await s3.create(
            {
                "modes": ["dry-run", "background"],
                "mode": "background",
                "host_app": {"name": "OmniHub", "supports_chat_delegate": True},
            }
        )
        s3.media(_frame_bytes(1))
        b3 = s3.brain(planning=True)
        t3 = asyncio.create_task(b3.run("Ask chat"))
        delegated = await ws3.next_of("host.chat.delegate")
        await s3.receive(
            json.dumps(
                {
                    "type": "host.chat.result",
                    "data": {"call_id": delegated["data"]["call_id"], "ok": False, "error": "no chat model connected"},
                }
            )
        )
        res3 = await run_acking(s3, ws3, t3)
        assert res3.status == "done"
        assert len(seen_err_prompts) == 2
        assert "no chat model connected" in seen_err_prompts[1]

    asyncio.run(run())


# ------------------------------------------------------------------ D: spoken confirm
def test_spoken_confirm_and_deny_when_auto_allow_false():
    assert spoken_confirmation("confirm") is True
    assert spoken_confirmation("Yes!") is True
    assert spoken_confirmation("cancel") is False
    assert spoken_confirmation("No.") is False
    assert spoken_confirmation("stop") is False
    assert spoken_confirmation("open Safari") is None

    async def run():
        cfg = Config(provider="fake:demo", decider="local")
        ws = FakeWS()
        s = Session(cfg, ws)
        await s.create({"modes": ["dry-run", "background"], "mode": "background", "listen_mode": "wake_phrase"})
        assert s.auto_allow is False

        gate = WireGate(s, FakeDecider({"risk": 1.0}))
        s.cmd_id = "c_000000000001"
        cmd = parse_line("press cmd+delete")
        v = await gate.assess(cmd, None, "delete")

        # Approve via spoken "yes"
        ask_task = asyncio.create_task(gate.ask(cmd, v))
        await ws.next_of("confirm.request")
        await s._handle_hands_free_text("Yes")
        assert await asyncio.wait_for(ask_task, 2.0) is True

        # Deny via spoken "cancel"
        s.cmd_id = "c_000000000002"
        ask_task2 = asyncio.create_task(gate.ask(cmd, v))
        await ws.next_of("confirm.request")
        await s._handle_hands_free_text("Cancel")
        assert await asyncio.wait_for(ask_task2, 2.0) is False

        # Deny via spoken "stop"
        s.cmd_id = "c_000000000003"
        ask_task3 = asyncio.create_task(gate.ask(cmd, v))
        await ws.next_of("confirm.request")
        await s._handle_hands_free_text("stop")
        assert await asyncio.wait_for(ask_task3, 2.0) is False

    asyncio.run(run())


# ------------------------------------------------------------------ D: segmentation pipeline + fake STT
def test_hands_free_segmentation_pipeline_wake_window_stop_busy_and_open_mic(monkeypatch):
    async def run():
        transcripts: list[str] = [
            "just background chatter",
            "Station, Open Safari",
            "Station",
            "scroll down",
            "station!",
            "too late utterance",
            "stop",
        ]
        started_tasks: list[tuple[str, bool]] = []
        stop_calls = 0

        async def fake_transcribe(self, pcm: bytes) -> str:
            assert len(pcm) > 0
            return transcripts.pop(0)

        now_val = [100.0]

        class FakeClock:
            def now(self) -> float:
                return now_val[0]

        cfg = Config(provider="fake:demo", decider="local")
        ws = FakeWS()
        s = Session(cfg, ws)
        s.clock = FakeClock()

        async def fake_start(text, mode=None, provider=None, decider=None, key=None, user=False):
            if s.turn_busy():
                raise ValueError("busy, stop the active task first")
            started_tasks.append((text, user))
            return {"task_id": len(started_tasks), "title": text}

        real_stop = s.stop

        async def fake_stop(notify=True):
            nonlocal stop_calls
            stop_calls += 1
            await real_stop(notify)

        monkeypatch.setattr(Session, "transcribe", fake_transcribe)
        monkeypatch.setattr(s, "start", fake_start)
        monkeypatch.setattr(s, "stop", fake_stop)

        await s.create({"modes": ["dry-run"], "mode": "dry-run", "listen_mode": "wake_phrase"})

        seq = 1

        async def speak_once():
            nonlocal seq
            # 300ms tone + 600ms silence -> triggers EnergyVAD start + end.
            pcm = _tone_pcm(0.30) + _silence_pcm(0.60)
            for chunk in _audio_frames(pcm, start_seq=seq):
                s.media(chunk)
                seq += 1
            if s._hf_task:
                await asyncio.wait_for(s._hf_task, 5.0)

        # 1. Unaddressed chatter -> voice.transcript(woke=False), no task.
        await speak_once()
        t1 = await ws.next_of("voice.transcript")
        assert t1["data"] == {"text": "just background chatter", "final": True, "woke": False}
        assert _schema_errors(t1) == []
        assert started_tasks == []

        # 2. Wake phrase + request -> voice.transcript(woke=True), voice.wake, start(user=True).
        await speak_once()
        t2 = await ws.next_of("voice.transcript")
        w2 = await ws.next_of("voice.wake")
        assert t2["data"]["woke"] is True
        assert w2["data"] == {"phrase": "Station", "text": "Open Safari"}
        assert _schema_errors(w2) == []
        assert started_tasks == [("Open Safari", True)]

        # 3. Bare wake phrase -> voice.wake(text="") and opens 10 s window.
        await speak_once()
        w3 = await ws.next_of("voice.wake")
        assert w3["data"] == {"phrase": "Station", "text": ""}

        # 4. Follow-up within 10 s -> executes without repeating wake phrase!
        now_val[0] += 5.0
        await speak_once()
        assert started_tasks[-1] == ("scroll down", True)

        # 5. Bare wake phrase again, then > 10 s passes -> window expires.
        await speak_once()
        await ws.next_of("voice.wake")
        now_val[0] += 11.0
        await speak_once()
        assert len(started_tasks) == 2  # "too late utterance" ignored

        # 6. Stop word -> calls stop().
        await speak_once()
        assert stop_calls == 1

        # 7. Busy session emits an error instead of crashing.
        transcripts.append("Station, open Notes")
        s.acting = True
        await speak_once()
        s.acting = False
        err = await ws.next_of("error")
        assert "busy" in err["data"]["message"].lower()

        # 8. open_mic uses decider addressing check (ignores low p, accepts high p).
        await s.receive(json.dumps({"type": "session.config", "data": {"listen_mode": "open_mic"}}))

        class FixedAddressDecider:
            async def decide(self, questions, *, text="", images=(), state=None):
                p = 0.9 if "open" in text.lower() else 0.1
                return [Answer(questions[0].name, "predicate", probability=p)]

        monkeypatch.setattr("voice_station.server.session.get_decider", lambda spec, c: FixedAddressDecider())
        transcripts.extend(["nice weather today", "open Calculator"])
        await speak_once()
        assert len(started_tasks) == 2  # unaddressed ignored
        await speak_once()
        assert started_tasks[-1] == ("open Calculator", True)

        # Every emitted event conforms to the v1 protocol schema.
        for ev in ws.events:
            assert _schema_errors(ev) == [], (ev["type"], _schema_errors(ev))

    asyncio.run(run())
