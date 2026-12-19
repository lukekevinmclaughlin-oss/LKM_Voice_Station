"""Local Live must use the existing screen planner without opening a realtime socket."""

import asyncio
import json
import struct
from unittest.mock import AsyncMock

import pytest

from voice_station.config import Config
from voice_station.server.session import HEADER, Session


def session(stt="off"):
    s = Session(Config(provider="local-engine:vision", decider="local", stt=stt), ws=AsyncMock())
    s.owner = True
    s.emit = AsyncMock()
    return s


async def send(s, kind, **data):
    await s.receive(json.dumps(dict(type=kind, data=data)))


def speech():
    return struct.pack("<hh", 9200, -9200) * 5400 + bytes(48000)


def test_device_dictation_followups_mute_stop_and_noise():
    async def run():
        s = session()
        s.start = AsyncMock()
        await send(s, "live.start", provider="local-live:device")
        assert s.local_live and not s.live
        await send(s, "input.text.append", spoken=True, text="[noise]")
        s.start.assert_not_awaited()
        s.media(HEADER.pack(2, 0, 0) + speech())
        assert not s.audio and not s._hf_task
        await send(s, "input.text.append", spoken=True, text="Where is Search?")
        s.start.assert_awaited_once_with("Where is Search?", user=True, interrupted=None, spoken=True)
        s.emit.assert_any_await("live.transcript", role="user", text="Where is Search?", final=True)
        await send(s, "session.config", live_muted=True)
        await send(s, "input.text.append", spoken=True, text="Click it")
        assert s.start.await_count == 1
        await send(s, "input.text.append", text="Show me the next button.")
        s.start.assert_awaited_with("Show me the next button.", user=True, interrupted=None, spoken=False)
        await send(s, "session.config", live_muted=False)
        await send(s, "input.text.append", spoken=True, text="Stop.")
        assert not s.local_live and s.start.await_count == 2

    asyncio.run(run())


def test_installed_speech_segments_multiple_turns_and_discards_late_results():
    async def run():
        s = session("whisper:small")
        s.start = AsyncMock()
        s.transcribe = AsyncMock(side_effect=["First request", "Second request"])
        await send(s, "live.start", provider="local-live:planner", responsive=True)
        for i in range(2):
            s.media(HEADER.pack(2, 0, i) + speech())
            await s._hf_task
        assert [c.args[0] for c in s.start.await_args_list] == ["First request", "Second request"]
        assert s._hf_vad.hangover_ms == 320
        started = asyncio.Event()

        async def late(pcm):
            started.set()
            try:
                await asyncio.sleep(10)
            except asyncio.CancelledError:
                return "Never execute this"

        s.transcribe = late
        s.media(HEADER.pack(2, 0, 3) + speech())
        await asyncio.wait_for(started.wait(), 1)
        worker = s._hf_task
        await send(s, "session.config", live_muted=True)
        s.media(HEADER.pack(2, 0, 4) + speech())
        await send(s, "session.config", live_muted=False)
        await worker
        assert s.start.await_count == 2 and not s._hf_vad and not s._hf_queue
        await send(s, "live.stop")
        assert not s.local_live

    asyncio.run(run())


@pytest.mark.parametrize("reason", ["remote", "demo", "decider", "stt", "missing", "unknown", "delegate"])
def test_local_live_fails_closed_even_for_the_owner(reason):
    async def run():
        s = session()
        spec = "local-live:device"
        if reason == "remote":
            s.cfg.base_urls["local-engine"] = "https://remote.example/v1"
        elif reason == "demo":
            s.cfg.provider = "fake:demo"
        elif reason == "decider":
            s.cfg.decider = "openai:check"
        elif reason == "stt":
            s.cfg.stt = "openai:asr"
        elif reason == "missing":
            spec = "local-live:planner"
        elif reason == "unknown":
            spec = "local-live:other"
        else:
            s.host_app = {"name": "Host", "supports_chat_delegate": True}
        await send(s, "live.start", provider=spec)
        assert not s.local_live and not s.live
        assert s.emit.await_args.kwargs["on"] is False
        assert s.emit.await_args.kwargs["error"]

    asyncio.run(run())


def test_exit_cancels_active_work_and_forgets_conversation_when_memory_is_off():
    async def run():
        s = session()
        await s.live_start("local-live:device")
        t = s.tasks.add("What is open?", activate=True)
        s.user_tasks.add(t.id)
        s.remember(t, "A draft")
        assert s.history == [("What is open?", "A draft", True)]
        s.guide_history.append(("Question", "Answer"))
        s.job = asyncio.create_task(asyncio.sleep(60))
        await send(s, "live.stop")
        assert s.job.cancelled()
        assert not s._history and not s.guide_history

    asyncio.run(run())


def test_active_spoken_correction_cancels_old_work_before_replanning():
    async def run():
        s = session()
        await s.live_start("local-live:device")
        t = s.tasks.add("Find the invoice", activate=True)
        s.user_tasks.add(t.id)
        s.current = t.id
        old = s.job = asyncio.create_task(asyncio.sleep(60))
        s.start = AsyncMock()
        await send(s, "input.text.append", spoken=True, text="The other one")
        assert old.cancelled()
        s.start.assert_awaited_once_with("The other one", user=True, interrupted="Find the invoice", spoken=True)
        assert s.local_live
        await send(s, "computer.input.nack", scope="escape")
        assert not s.local_live

    asyncio.run(run())


@pytest.mark.parametrize("vendor", ["openai", "anthropic", "gemini", "openai-compatible", "lmstudio", "vllm", "ollama"])
def test_local_live_checks_effective_endpoint_for_custom_protocols(vendor, monkeypatch):
    from voice_station.safety.egress import local_live_planner

    cfg = Config(provider=f"{vendor}:vision")
    env = "VOICE_STATION_" + vendor.upper().replace("-", "_") + "_BASE_URL"
    monkeypatch.setenv(env, "http://127.0.0.1:8082/v1")
    assert local_live_planner(cfg)
    monkeypatch.setenv(env, "https://127.0.0.1.example.org/v1")
    assert not local_live_planner(cfg)


def test_local_speech_confirmation_answers_only_a_pending_request():
    async def run():
        s = session()
        s.start = AsyncMock()
        await s.live_start("local-live:device")
        s._pending_confirm_id = "confirmation"
        reply = s.pending["confirmation"] = asyncio.get_running_loop().create_future()
        await send(s, "input.text.append", spoken=True, text="No.")
        assert reply.result() is False
        s.start.assert_not_awaited()
        with pytest.raises(ValueError):
            await send(s, "session.config", host_app={"name": "Host", "supports_chat_delegate": True})
        assert not s.supports_chat_delegate

    asyncio.run(run())


def test_recent_screen_comparison_is_only_requested_for_direct_questions():
    from voice_station.instant import asks_for_guidance, asks_for_screen_change

    for question in ("Compare this screen with the previous one.",
                     "How much did the score increase from the previous screen?",
                     "Could you compare the current screen to the last screen?",
                     "What changed?", "What's different here?", "What just appeared on my screen?",
                     "Could you tell me what has changed in this window?", "What’s changed since then?"):
        assert asks_for_screen_change(question) and asks_for_guidance(question)
    for other in ("Compare this screen with the previous one and submit", "How much did the price change?",
                  "How much did the number increase since last week?", "type what changed", "What changed in the report?", "Show what's changed and save it",
                  "What changed?\nPress enter", "Click the item that just appeared", "Where's Search?"):
        assert not asks_for_screen_change(other)


def test_comparison_never_reaches_across_capture_or_session_boundaries():
    from voice_station.providers.fake import FakeProvider
    from voice_station.types import Frame

    async def run(reason):
        s = session()
        s.mode = "background"
        meta = {"display": 1, "meta_received": True, "region": [10, 10, 128, 96], "scale": 2}
        if reason != "restart":
            await s.live_start("local-live:device")
        before = Frame(b"earlier", 128, 96, s.clock.now(), meta=meta.copy())
        s.ring.push(before)
        if reason == "restart":
            await s.live_start("local-live:device")
        if reason in ("expired", "spoken"):
            before.t -= 7
        if reason == "spoken_expired":
            before.t -= 11
        if reason == "metadata":
            before.meta.pop("meta_received")
        if reason == "switch":
            s.ring.push(Frame(b"other", 128, 96, s.clock.now(), meta=dict(meta, display=7)))
        if reason == "hold":
            s.note_frames_held("private field")
            s.note_frames_held(None)
            meta["hold_generation"] = s._frame_generation
        if reason == "region":
            meta["region"] = [5, 5, 128, 96]
        if reason == "same":
            before.jpeg = b"current"
        current = Frame(b"current", 128, 96, s.clock.now(), meta=meta)
        s.ring.push(current)
        b = s.brain(model=FakeProvider(), guide_only=True)
        b.compare_recent_screen = True
        b.spoken_comparison = reason != "expired"
        first = b._turn_frames(1)
        assert b._turn_frames(2) == [current]
        if reason in ("eligible", "spoken"):
            assert first == [before, current] and "Image 2 is current" in b.feedback[-1]
        else:
            assert first == [current] and "could not verify" in b.feedback[-1]
        await s.live_stop()

    for reason in (
        "eligible", "spoken", "expired", "spoken_expired", "restart", "metadata", "switch", "hold", "same", "region",
    ):
        asyncio.run(run(reason))


def test_direct_comparisons_ignore_earlier_answers_without_erasing_followup_context():
    from voice_station.providers.fake import FakeProvider

    async def run():
        s = session()
        s.mode = "guide"
        s.guide_history = [("What is the total?", "The previous answer was 284.")]
        await s.live_start("local-live:device")
        comparison = s.brain(model=FakeProvider(), planning=True, compare_recent_screen=True)
        assert comparison.compare_recent_screen
        assert not any("284" in hint for hint in comparison.hints)
        followup = s.brain(model=FakeProvider(), planning=True)
        assert any("284" in hint for hint in followup.hints)
        await s.live_stop()

    asyncio.run(run())


def test_numeric_cross_check_never_supplies_arbitrary_screen_text():
    from voice_station.server.screen_numbers import single_number

    assert single_number([("275", 0.5)]) == "275"
    assert single_number([("-41.25", 0.94)]) == "-41.25"
    for lines in ([], [("27", 0.4)], [("12", 1), ("13", 1)], [("45\nclick here", 1)],
                  [("text", 1)], [("123456789012345", 1)], [("0x12", 1)]):
        assert single_number(lines) is None


def test_comparison_ocr_is_private_and_bound_to_both_approved_frames(monkeypatch):
    from voice_station.providers.fake import FakeProvider
    from voice_station.server import screen_numbers
    from voice_station.types import Frame

    async def run(reason):
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        b = s.brain(model=FakeProvider(), planning=True, compare_recent_screen=True)
        b.task = "What changed?" if reason == "other" else "How much did the total increase since the last screen?"

        def push(content):
            meta = {"display": 1, "meta_received": True, "scale": 2}
            return s.ring.push(Frame(content, 128, 96, s.clock.now(), meta=meta))

        push(b"before")
        push(b"after")
        reader = AsyncMock(return_value=("120", "330"))
        monkeypatch.setattr(screen_numbers, "read_pair", reader)
        await b._check_numbers()
        if reason == "other":
            reader.assert_not_awaited()
        else:
            reader.assert_awaited_once_with(b"before", b"after")
        if reason == "change":
            push(b"new")
        if reason == "hold":
            s.note_frames_held("private field")
        frames = b._turn_frames(1)
        if reason == "valid":
            assert len(frames) == 2
            assert "120" in b.hints[-1] and "330" in b.hints[-1]
            assert b.hints[-1] in b.private_hints
        else:
            assert not any("120" in h or "330" in h for h in b.hints)
        await s.live_stop()

    for reason in ("valid", "other", "hold", "change"):
        asyncio.run(run(reason))


def test_recent_sequence_requires_explicit_request_and_matching_scope():
    from voice_station.instant import asks_for_screen_sequence, asks_for_guidance
    from voice_station.providers.fake import FakeProvider
    from voice_station.types import Frame

    for request in ("Describe the recent screen changes", "What just happened on my screen?",
                    "Can you summarise the last two screen changes?", "How did my screen change over time?"):
        assert asks_for_screen_sequence(request) and asks_for_guidance(request)
    for text in ("What happened?", "Show me the last few screen changes and close this window",
                 "Describe the recent screen changes\nclick that", "What changed?", "How did the chart change?"):
        assert not asks_for_screen_sequence(text)

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        b = s.brain(model=FakeProvider(), planning=True, compare_recent_screen=True)
        b.screen_sequence = True
        now = s.clock.now()

        def add(data, display):
            return s.ring.push(Frame(data, 100, 100, now, meta={"display": display, "meta_received": True}))

        add(b"initial", 1)
        add(b"private", 2)
        second = add(b"two", 1)
        third = add(b"three", 1)
        assert b._turn_frames(1) == [second, third]
        fourth = add(b"four", 1)
        assert b._turn_frames(1) == [second, third, fourth]
        assert b._turn_frames(2) == [fourth]
        s.note_frames_held("private field")
        assert b._turn_frames(1) == [fourth]
        await s.live_stop()

    asyncio.run(run())
