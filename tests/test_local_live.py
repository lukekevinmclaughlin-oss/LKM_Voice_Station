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
                     "Compare the screen with the previous one.", "Compare my screen to the last screen.",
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
            reader.assert_awaited_once_with(b"before", b"after", standby=s.digit_standby)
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


def test_sequence_reading_requires_the_same_three_approved_frames(monkeypatch):
    from voice_station.providers.fake import FakeProvider
    from voice_station.server import screen_numbers
    from voice_station.types import Frame

    async def run(reason):
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        b = s.brain(model=FakeProvider(), planning=True, compare_recent_screen=True)
        b.screen_sequence = True
        b.task = "Walk me through the last few screen changes."

        def push(content, display=1):
            meta = {"display": display, "meta_received": True, "scale": 2}
            return s.ring.push(Frame(content, 128, 96, s.clock.now(), meta=meta))

        push(b"first", 2 if reason == "scope" else 1)
        push(b"second")
        push(b"third")
        reader = AsyncMock(return_value=("410", "762", "230"))
        monkeypatch.setattr(screen_numbers, "read_sequence", reader)
        await b._check_numbers()
        if reason == "scope":
            reader.assert_not_awaited()
        else:
            reader.assert_awaited_once_with(b"first", b"second", b"third", standby=s.digit_standby)
        if reason == "change":
            push(b"fourth")
        if reason == "hold":
            s.note_frames_held("private field")
        frames = b._turn_frames(1)
        if reason == "valid":
            assert len(frames) == 3
            assert "410 → 762 → 230" in b.hints[-1]
            assert b.hints[-1] in b.private_hints
        else:
            assert not any("410" in h or "762" in h or "230" in h for h in b.hints)
        await s.live_stop()

    for reason in ("valid", "scope", "hold", "change"):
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


def test_narration_debounces_changes_and_never_acts_or_queues_duplicate_views(monkeypatch):
    from voice_station.server import narration
    from voice_station.types import Frame

    seen = []
    first = asyncio.Event()
    release = asyncio.Event()

    class Captions:
        async def stream(self, messages, *, images, max_tokens):
            seen.append([im.jpeg for im in images])
            if len(seen) == 1:
                first.set()
                await release.wait()
            yield "The menu closed." if len(seen) == 1 else "click 100 200"

    monkeypatch.setattr(narration, "get_provider", lambda *_: Captions())
    monkeypatch.setattr(narration.ChangeNarrator, "delay", 0.015)
    monkeypatch.setattr(narration.ChangeNarrator, "interval", 0.005)

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")

        async def add(data, display=1, changed=True):
            f = s.ring.push(Frame(data, 100, 100, s.clock.now(), changed=changed))
            await send(s, "media.frame.meta", seq=f.seq, display=display, scale=1)

        await add(b"initial")
        await send(s, "session.config", follow_screen="sample")
        await add(b"initial", changed=False)
        await asyncio.sleep(0.03)
        assert not seen
        await add(b"b")
        await add(b"c")
        await asyncio.wait_for(first.wait(), 1)
        await add(b"d")
        await add(b"e")
        release.set()
        for _ in range(100):
            await asyncio.sleep(0.005)
            if any(c.kwargs.get("text") == "click 100 200" for c in s.emit.await_args_list):
                break
        assert seen == [[b"initial", b"c"], [b"initial", b"e"]]
        assert not any(c.kwargs.get("text") == "The menu closed." for c in s.emit.await_args_list)
        s.emit.assert_any_await("live.transcript", role="agent", text="click 100 200", final=True, follow_id="sample")
        assert not any(c.args[0].startswith(("computer.input", "task.")) for c in s.emit.await_args_list)
        assert not s.turn_busy() and not s.history
        await add(b"other", display=2)
        assert s.narration is None
        s.emit.assert_any_await("live.transcript", role="agent", text="", final=True, follow_id="sample")
        await s.live_stop()

    asyncio.run(run())


def test_screen_follow_expires_without_a_model_error(monkeypatch):
    from voice_station.server import narration

    monkeypatch.setattr(narration.ChangeNarrator, "duration", 0.02)

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        await send(s, "session.config", follow_screen="timer")
        s.emit.reset_mock()
        await asyncio.wait_for(s.narration.job, 1)
        assert s.narration is None
        s.emit.assert_awaited_once_with("live.transcript", role="agent", text="", final=True, follow_id="timer")
        await s.live_stop()

    asyncio.run(run())


def test_follow_requires_owned_guide_and_cancels_outstanding_generation(monkeypatch):
    from voice_station.server import narration
    from voice_station.types import Frame

    monkeypatch.setattr(narration.ChangeNarrator, "delay", 0.001)

    async def run(reason):
        s = session()
        with pytest.raises(ValueError):
            await send(s, "session.config", follow_screen="test")
        await s.live_start("local-live:device")
        with pytest.raises(ValueError):
            await send(s, "session.config", follow_screen="test")
        s.mode = "guide"
        s.owner = False
        with pytest.raises(ValueError):
            await send(s, "session.config", follow_screen="test")
        s.owner = True
        started = asyncio.Event()

        async def delayed(*_):
            started.set()
            await asyncio.sleep(20)
            return "Should not be spoken"

        monkeypatch.setattr(narration.ChangeNarrator, "describe", delayed)
        await send(s, "session.config", follow_screen="test")
        for data in [b"one", b"two"]:
            f = s.ring.push(Frame(data, 100, 100, s.clock.now()))
            await send(s, "media.frame.meta", seq=f.seq, display=1)
        await asyncio.wait_for(started.wait(), 1)
        job = s.narration.job
        if reason == "hold":
            s.note_frames_held("secure_input")
        elif reason == "cancel":
            await send(s, "session.config", follow_screen="")
        elif reason == "mute":
            await send(s, "session.config", live_muted=True)
        else:
            await s.live_stop()
        await asyncio.gather(job, return_exceptions=True)
        assert s.narration is None and job.cancelled()
        assert not any(c.kwargs.get("follow_id") for c in s.emit.await_args_list)
        await s.live_stop()

    for reason in ("hold", "cancel", "mute", "stop"):
        asyncio.run(run(reason))


def test_narration_preview_scales_only_large_frames_preserving_original():
    from io import BytesIO

    from PIL import Image

    from voice_station.server.narration import preview
    from voice_station.types import Frame

    data = BytesIO()
    Image.new("RGB", (1280, 960), "red").save(data, "JPEG")
    original = Frame(data.getvalue(), 1280, 960, 2.0, seq=4)
    small = preview(original, 768)
    assert (small.width, small.height, small.seq) == (768, 576, 4)
    assert preview(small, 768) is small
    assert (original.width, original.jpeg) == (1280, data.getvalue())


def test_long_spoken_comparison_keeps_both_views_without_increasing_ring_capacity():
    from voice_station.providers.fake import FakeProvider
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        b = s.brain(model=FakeProvider(), planning=True, compare_recent_screen=True)
        b.spoken_comparison = True

        async def add(data, changed, display=1):
            f = s.ring.push(Frame(data, 100, 100, s.clock.now(), changed=changed))
            await send(s, "media.frame.meta", seq=f.seq, display=display)
            return f

        old = await add(b"first", True)
        old.t -= 8.5
        await add(b"last", True)
        for _ in range(15):
            latest = await add(b"last", False)
        assert len(s.ring.latest(100)) <= s.cfg.ring_size
        assert b._turn_frames(1) == [old, latest]
        old.t -= 2
        assert b._turn_frames(1) == [latest]
        await add(b"private", True, display=2)
        same = await add(b"private", False)
        assert b._turn_frames(1) == [same]
        await s.live_stop()

    asyncio.run(run())


def test_fast_comparison_reduces_prior_images_only_and_rechecks_after_resize():
    from io import BytesIO

    from PIL import Image

    from voice_station.providers.fake import FakeProvider
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=True)
        b = s.brain(model=FakeProvider(), planning=True, compare_recent_screen=True)
        b.screen_sequence = True
        for color in ("red", "green", "blue"):
            data = BytesIO()
            Image.new("RGB", (1280, 960), color).save(data, "JPEG")
            s.ring.push(Frame(data.getvalue(), 1280, 960, s.clock.now(), meta={"meta_received": True, "display": 1}))
        await b._prepare_images()
        views = b._turn_frames(1)
        assert [f.width for f in views] == [896, 896, 1280]
        assert views[-1] is s.ring.newest()
        assert all(f.width == 1280 for f in s.ring.latest(3))
        s.note_frames_held("secure_input")
        assert b._turn_frames(1) == [views[-1]]
        await s.live_stop()

    asyncio.run(run())


def test_quick_read_requires_current_pair_and_never_uses_the_action_channel(monkeypatch):
    from voice_station.server import screen_numbers
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")

        def add(data):
            return s.ring.push(Frame(data, 100, 100, s.clock.now(), meta={"display": 1, "meta_received": True}))

        before, after = add(b"first"), add(b"last")
        monkeypatch.setattr(screen_numbers, "read_pair", AsyncMock(return_value=("25", "51")))
        s.emit.reset_mock()
        await screen_numbers.quick_read(s, before, after, current=lambda: True, follow_id="a")
        s.emit.assert_awaited_once_with("live.transcript", role="agent", text="25 → 51", final=False, reading=True, follow_id="a")
        s.emit.reset_mock()
        await screen_numbers.quick_read(s, before, after, current=lambda: False)
        add(b"new")
        await screen_numbers.quick_read(s, before, after, current=lambda: True)
        add(b"last")
        s.note_frames_held("secure_input")
        await screen_numbers.quick_read(s, before, after, current=lambda: True)
        s.emit.assert_not_awaited()
        await s.live_stop()

    asyncio.run(run())


def test_sustained_guide_keeps_recent_answers_private_and_out_of_comparisons():
    from voice_station.providers.fake import FakeProvider

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")

        def brain(compare=False):
            return s.brain(model=FakeProvider(), planning=True, compare_recent_screen=compare)

        s.guide_history = [(f"turn-{i:02}", f"answer-{i:02}") for i in range(13)]
        b = brain()
        hint = next(h for h in b.hints if "answer-12" in h)
        assert hint in b.private_hints and "answer-00" not in hint
        assert hint.index("answer-01") < hint.index("answer-12")
        assert not any("answer-" in h for h in brain(True).hints)
        s.guide_history = [(str(i) * 100, "long reply " * 50) for i in range(12)]
        assert len(brain().private_hints[-1]) < 3800
        await s.live_stop()
        assert not s.guide_history

    asyncio.run(run())


def test_overview_reply_never_uses_thumbnail_coordinates():
    from io import BytesIO

    from PIL import Image

    from voice_station.commands import parse_line
    from voice_station.providers.fake import FakeProvider
    from voice_station.types import Frame

    async def run(fast, numeric=False, changed=False):
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=fast)
        b = s.brain(model=FakeProvider(), planning=True, compare_recent_screen=True)
        b.task = "How much did the score increase from the previous screen?" if numeric else "What changed?"

        def push(color):
            data = BytesIO()
            Image.new("RGB", (1024, 810), color).save(data, "JPEG")
            return s.ring.push(Frame(data.getvalue(), 1024, 810, s.clock.now(), meta={"meta_received": True, "display": 1}))

        push("red")
        original = push("blue")
        await b._prepare_images()
        if changed:
            original = push("green")
        pair = b._turn_frames(1)
        small = fast and not numeric and not changed
        if small:
            assert [f.width for f in pair] == [576, 576]
            assert b.refuses(parse_line('point 100 200 "preview"'))
            assert b.refuses(parse_line("inspect 10 20 30 40"))
        else:
            assert pair[-1] is original
        assert not b.refuses(parse_line('say "The filter changed"'))
        assert b.refuses(parse_line("click 12 22"))
        assert all(f.width == 1024 for f in s.ring.latest(3))
        await s.live_stop()

    asyncio.run(run(False))
    asyncio.run(run(True))
    asyncio.run(run(True, numeric=True))
    asyncio.run(run(True, changed=True))


@pytest.mark.parametrize(
    "text,expected",
    [
        ("What's on my screen?", True),
        ("Which project is about shipping? Give just the project name.", True),
        ("Describe this window.", True),
        ("Which filter is selected?", True),
        ("Could you tell me what tab is currently active?", True),
        ("What view is open now?", True),
        ("Which filter is selected and click it", False),
        ("Click the selected tab", False),
        ("Which tab is selected?\nShow me.", False),
        ("Which tab is selected for Project 3?", False),
        ("Which row has 44?", False),
        ("What can you see here and click it?", False),
        ("Type what do you see", False),
        ("Describe my screen. Point to Settings", False),
        ("Which task has the exact date?", False),
        ("Where is the project?", False),
        ("What does the small print say?", False),
    ],
)
def test_overview_is_for_descriptions_only(text, expected):
    from voice_station import instant

    assert instant.asks_for_overview(text) == expected
    if expected:
        assert instant.asks_for_guidance(text)


def test_single_overview_is_bound_to_the_frame_and_never_targets_a_coordinate():
    from io import BytesIO

    from PIL import Image

    from voice_station.commands import parse_line
    from voice_station.providers.fake import FakeProvider
    from voice_station.types import Frame

    async def run(fast, text, expect_small):
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=fast)
        b = s.brain(model=FakeProvider(), planning=True)
        b.task = text
        jpeg = BytesIO()
        Image.new("RGB", (1100, 670), "red").save(jpeg, "JPEG")

        def add():
            return s.ring.push(
                Frame(jpeg.getvalue(), 1100, 670, s.clock.now(), meta={"meta_received": True, "display": 1})
            )

        original = add()
        await b._prepare_images()
        frame = b._turn_frames(1)[-1]
        assert (frame.width == 640) == expect_small
        if expect_small:
            assert b.refuses(parse_line("point 100 200"))
            assert b.refuses(parse_line("inspect 10 20 30 40"))
            assert not b.refuses(parse_line('say "A project board"'))
        assert s.ring.newest() is original
        assert b._turn_frames(2)[-1] is original
        latest = add()
        assert b._turn_frames(1)[-1] is latest
        await s.live_stop()

    asyncio.run(run(True, "Describe this page.", True))
    asyncio.run(run(True, "Which option is selected?", True))
    asyncio.run(run(False, "Which option is selected?", False))
    asyncio.run(run(False, "Describe this page.", False))
    asyncio.run(run(True, "Where is Search?", False))


def test_guide_anchor_is_scoped_and_excluded_from_comparisons():
    from voice_station.providers.fake import FakeProvider
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")

        async def view(display):
            f = s.ring.push(Frame(b"image", 192, 108, s.clock.now()))
            await send(s, "media.frame.meta", seq=f.seq, display=display, scale=1)

        await view(1)
        s._first_exchange = ("Original?", "First answer")
        s.guide_history = [(f"turn{i}", "answer " * 70) for i in range(12)]
        b = s.brain(model=FakeProvider(), planning=True)
        hint = b.private_hints[-1]
        assert "First answer" in hint and "turn11" in hint and len(hint) < 3800
        s.guide_history.append(("What changed?", "Screen change (older to newer): Red to blue"))
        latest = s.brain(model=FakeProvider(), planning=True).private_hints[-1]
        assert latest.index("First answer") < latest.index("Red to blue") < latest.index("previous means")
        compare = s.brain(model=FakeProvider(), planning=True, compare_recent_screen=True)
        assert not any("First answer" in h for h in compare.hints)
        await view(1)
        assert s._first_exchange
        await view(2)
        assert not s.guide_history and s._first_exchange is None and b.guide_epoch != s._guide_epoch
        s.guide_history.append(("another", "private"))
        s.note_frames_held("secure_input")
        assert not s.guide_history
        await s.live_stop()

    asyncio.run(run())


def test_strict_target_check_handles_changes_even_inside_grace_period():
    from io import BytesIO

    from PIL import Image

    from voice_station.commands import parse_line
    from voice_station.server.dispatch import stale
    from voice_station.types import Frame

    def frame(color):
        data = BytesIO()
        Image.new("RGB", (100, 100), color).save(data, "JPEG")
        return Frame(data.getvalue(), 100, 100, 0)

    old, new = frame("blue"), frame("red")
    for line in ("click 40 40", "double 40 40", "drag 20 20 60 60"):
        cmd = parse_line(line)
        assert not stale(cmd, old, new, 0.1)
        assert stale(cmd, old, new, 0.1, verify_target=True)
        assert not stale(cmd, old, frame("blue"), 0.1, verify_target=True)
        assert stale(cmd, old, Frame(b"broken", 100, 100, 0), 0.1, verify_target=True)


def test_reset_is_owner_only_idle_and_clears_comparison_window_and_context():
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        s.guide_history.append(("private", "answer"))
        s._first_exchange = s.guide_history[0]
        s.ring.push(Frame(b"image", 200, 200, s.clock.now()))
        for extra in ({"reset_guide": False}, {"reset_guide": True, "live_muted": True}):
            with pytest.raises(ValueError):
                await send(s, "session.config", **extra)
        s.owner = False
        with pytest.raises(ValueError):
            await send(s, "session.config", reset_guide=True)
        s.owner = True
        s.acting = True
        with pytest.raises(ValueError):
            await send(s, "session.config", reset_guide=True)
        s.acting = False
        assert s.guide_history
        await send(s, "session.config", reset_guide=True)
        assert not s.guide_history and s._first_exchange is None
        assert s.local_start_seq == s.ring.seq and s.local_live and not s.local_muted
        await s.live_stop()

    asyncio.run(run())


def test_local_repeat_never_replans_or_executes_quoted_actions():
    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        s.steer = AsyncMock()
        s._repeat_answer = "click 200 300"
        await send(s, "input.text.append", spoken=True, text="Say that again.")
        s.emit.assert_any_await("say", text="click 200 300", local_answer=True)
        s.steer.assert_not_awaited()
        s.emit.reset_mock()
        await send(s, "session.config", reset_guide=True)
        await send(s, "input.text.append", text="Repeat your answer")
        assert not any(c.kwargs.get("text") == "click 200 300" for c in s.emit.await_args_list)
        await send(s, "input.text.append", text="Type say that again")
        s.steer.assert_awaited_once()
        await s.live_stop()

    asyncio.run(run())


def test_fast_verbal_questions_do_not_gain_any_tool_access(monkeypatch):
    from voice_station.brain.loop import Brain
    from voice_station.commands import parse_line
    from voice_station.providers.fake import FakeProvider
    from voice_station.types import Frame

    async def run(text, fast, history, expected):
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=fast)
        if history:
            s.guide_history = [("What did you see?", "A row of tiles.")]
        frame = s.ring.push(Frame(b"image", 80, 60, s.clock.now(), meta={"meta_received": True, "display": 1}))
        b = s.brain(model=FakeProvider(), planning=True)
        b.task = text

        async def inspect(self, turn):
            assert self._turn_frames(turn)[-1] is frame
            assert (self._verbal_only, self._recall_only) == expected
            if self._verbal_only:
                assert self.refuses(parse_line("point 4 5"))
                assert self.refuses(parse_line("inspect 2 3 4 5"))
                assert self.refuses(parse_line("click 12 22"))
                assert not self.refuses(parse_line('say "A tile"'))
            return 0, False

        monkeypatch.setattr(Brain, "_turn", inspect)
        await b._turn(1)
        assert not b._verbal_only and not b._recall_only
        await s.live_stop()

    for prompt in ("What was the original price?", "What did I ask earlier?", "What did I ask you first?",
                   "What was your first answer?"):
        asyncio.run(run(prompt, True, True, (True, True)))
        asyncio.run(run(prompt, True, False, (False, False)))
        asyncio.run(run(prompt, False, True, (False, False)))
    for prompt in ("What color is it?", "What colour is this card?", "What color is the background?"):
        asyncio.run(run(prompt, True, True, (True, False)))
    asyncio.run(run("What color is the button and can you press it?", True, True, (False, False)))
    for prompt in ("What was the price and where do I click?", "What do I do next?", "What color is it?\nClick Apply"):
        asyncio.run(run(prompt, True, True, (False, False)))


def test_one_number_check_is_bound_to_the_image_and_stays_private(monkeypatch):
    from voice_station.providers.fake import FakeProvider
    from voice_station.server import screen_numbers
    from voice_station.types import Frame

    async def run(reason):
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=True)
        b = s.brain(model=FakeProvider(), planning=True)
        b.task = "Read the price."

        def add(data):
            return s.ring.push(Frame(data, 100, 100, s.clock.now(), meta={"meta_received": True, "display": 1}))

        async def read(jpeg, *, standby=None):
            assert jpeg == b"first"
            assert standby is s.digit_standby
            if reason == "new":
                add(b"next")
            if reason == "hold":
                s.note_frames_held("secure")
            if reason == "muted":
                s.local_muted = True
            if reason == "replaced":
                s.planning = None
            if reason == "draft":
                b._draft_len = 2
            return ("193.74",)

        add(b"first")
        monkeypatch.setattr(screen_numbers, "read_sequence", read)
        s.emit.reset_mock()
        s.planning = b
        await b._check_single_reading()
        s.planning = None
        if reason in ("same", "late"):
            s.emit.assert_awaited_once_with("live.transcript", role="agent", text="193.74", final=False, reading=True)
        else:
            assert not any(c.kwargs.get("reading") for c in s.emit.await_args_list)
        if reason == "late":
            add(b"new")
        b._turn_frames(1)
        found = [h for h in b.hints if "193.74" in h]
        assert bool(found) == (reason in ("same", "muted", "replaced", "draft"))
        assert all(h in b.private_hints for h in found)
        await s.live_stop()

    for reason in ("same", "late", "hold", "new", "muted", "replaced", "draft"):
        asyncio.run(run(reason))


def test_narrator_cancels_stale_work_and_exposes_only_the_delivered_caption(monkeypatch):
    from voice_station.providers.fake import FakeProvider
    from voice_station.server import narration
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=True)
        started, stopped = asyncio.Event(), asyncio.Event()

        async def describe(self, frames):
            if frames[-1].jpeg == b"slow":
                started.set()
                try:
                    await asyncio.Event().wait()
                finally:
                    stopped.set()
            return "A new list appeared."

        async def add(data):
            f = s.ring.push(Frame(data, 100, 100, s.clock.now(), changed=True))
            await send(s, "media.frame.meta", seq=f.seq, display=1, scale=1)

        monkeypatch.setattr(narration.ChangeNarrator, "describe", describe)
        monkeypatch.setattr(narration.ChangeNarrator, "delay", 0.01)
        monkeypatch.setattr(narration, "quick_read", AsyncMock())
        await add(b"start")
        await send(s, "session.config", follow_screen="sample")
        await add(b"slow")
        await asyncio.wait_for(started.wait(), 1)
        await add(b"latest")
        await asyncio.wait_for(stopped.wait(), 1)
        for _ in range(100):
            if s.last_description:
                break
            await asyncio.sleep(0.005)
        assert s.last_description and s.narration
        b = s.brain(model=FakeProvider(), planning=True)
        assert any("new list" in h and h in b.private_hints for h in b.hints)
        c = s.brain(model=FakeProvider(), planning=True, compare_recent_screen=True)
        assert not any("new list" in h for h in c.hints)
        await send(s, "session.config", live_muted=True)
        assert s.last_description is None and s.narration is None
        await s.live_stop()

    asyncio.run(run())


def test_unambiguous_transitions_keep_the_reported_direction():
    from voice_station.server.session import _reported_transition

    assert _reported_transition("The balance fell from 5.2 to -4.7.") == ("5.2", "-4.7")
    assert _reported_transition("031 to -28.15") == ("031", "-28.15")
    assert _reported_transition("801 → 604.") == ("801", "604")
    for sentence in (
        "From 12 to 13 to 14", "In 2024 it changed from 1 to 5.", "From 1 to 2,000", "From 5 to 2x",
        "9 to 5 schedule", "8 to 4 to 7", "40 - 15", "2016 to 2018 holidays", "7 → 12%", "between 30 to 50",
    ):
        assert not _reported_transition(sentence)


def test_eight_hours_of_virtual_screen_updates_keep_history_and_frames_bounded():
    """Exercise an accelerated clock and the actual frame protocol without device IO."""
    from io import BytesIO

    from PIL import Image

    views = []
    for color in ("blue", "orange"):
        data = BytesIO()
        Image.new("RGB", (128, 96), color).save(data, "JPEG")
        views.append(data.getvalue())

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=True)
        for t in range(0, 8 * 3600, 2):
            s.clock.now = lambda t=t: t
            if t % 300 == 0:
                s.note_frames_held("secure_input")
                assert not s.guide_history and s.last_description is None
                s.note_frames_held(None)
            seq = 1 + t // 2
            s.media(HEADER.pack(1, t, seq) + views[(t // 10) % 2])
            await send(s, "media.frame.meta", seq=seq, display=1 + (t // 150) % 2, scale=1)
            assert not s.frame_hold()
            if t % 150 == 0:
                assert not s.guide_history
                s.guide_history.append(("What changed?", "A new page."))
            assert len(s.ring.latest(s.cfg.ring_size + 1)) <= s.cfg.ring_size
        assert s.ring.seq == 14400
        assert not s.turn_busy()
        await s.live_stop()
        assert not s.guide_history and not s.narration

    asyncio.run(run())


def test_standby_reader_warms_without_pixels_and_reaps_each_child(monkeypatch):
    from unittest.mock import Mock

    from voice_station.server import screen_numbers as numbers

    children = []

    async def launch():
        child = Mock(returncode=None, wait=AsyncMock())
        children.append(child)

        async def communicate(data):
            assert data == b"\x00\x00\x00\x03one"
            child.returncode = 0
            return b"21\n", None

        child.communicate = AsyncMock(side_effect=communicate)
        return child

    async def run():
        standby = numbers.StandbyReader()
        standby.prime()
        standby.prime()
        await standby.launch
        assert len(children) == 1
        children[0].communicate.assert_not_awaited()
        assert await numbers.read_sequence(b"", standby=standby) is None
        assert await numbers.read_sequence(b"one", standby=standby) == ("21",)
        await standby.launch
        assert len(children) == 2
        children[0].wait.assert_awaited_once()
        children[0].kill.assert_not_called()
        standby._discard()  # expire the idle worker
        standby.prime()
        await standby.close()  # stop while the next spawn is pending
        standby.prime()
        assert len(children) == 3 and not standby.child and not standby.launch
        for child in children[1:]:
            child.communicate.assert_not_awaited()
            child.kill.assert_called_once()
            child.wait.assert_awaited_once()

    monkeypatch.setattr(numbers.sys, "platform", "darwin")
    monkeypatch.setattr(numbers, "_launch", launch)
    asyncio.run(run())


def test_cancelled_read_does_not_leave_a_worker_or_reuse_its_pixels(monkeypatch):
    from unittest.mock import Mock

    from voice_station.server import screen_numbers as numbers

    async def run():
        event = asyncio.Event()
        child = Mock(returncode=None, wait=AsyncMock())

        async def hold(_data):
            event.set()
            await asyncio.Event().wait()

        child.communicate = hold
        monkeypatch.setattr(numbers, "_launch", AsyncMock(return_value=child))
        standby = numbers.StandbyReader()
        task = asyncio.create_task(numbers.read_sequence(b"test", standby=standby))
        await asyncio.wait_for(event.wait(), 1)
        task.cancel()
        with pytest.raises(asyncio.CancelledError):
            await task
        child.kill.assert_called_once()
        child.wait.assert_awaited_once()
        assert standby.take() is None
        await standby.close()

    monkeypatch.setattr(numbers.sys, "platform", "darwin")
    asyncio.run(run())


def test_empty_history_does_not_guess_past_values_from_current_pixels():
    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        s.steer = AsyncMock()
        prompt = "What was the previous number?"
        await send(s, "input.text.append", spoken=True, text=prompt)
        s.emit.assert_any_await("say", text="I don’t have an earlier answer in this conversation.", local_answer=True)
        s.steer.assert_not_awaited()
        s.guide_history.append(("Read the number", "54"))
        await send(s, "input.text.append", text=prompt)
        s.steer.assert_awaited_once_with(prompt, spoken=False)
        await s.live_stop()

    asyncio.run(run())


def test_follow_after_long_pause_describes_present_state_without_a_comparison(monkeypatch):
    from voice_station.server import narration
    from voice_station.types import Frame

    seen = []

    class Captions:
        async def stream(self, messages, *, images, max_tokens):
            seen.append(([image.jpeg for image in images], messages[0].content))
            yield "The archive is open." if len(images) == 1 else "The dashboard is open."

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")

        async def add(content, when, changed=True):
            f = s.ring.push(Frame(content, 100, 100, when, changed=changed))
            await send(s, "media.frame.meta", seq=f.seq, display=1, scale=1)

        async def delivered(expected):
            async with asyncio.timeout(2):
                while not s.last_description or s.last_description[2] != expected:
                    await asyncio.sleep(0.005)

        await add(b"initial", 1)
        await send(s, "session.config", follow_screen="timer")
        await add(b"archive", 12)
        await delivered("The archive is open.")
        assert seen[0][0] == [b"archive"] and "SILENT" not in seen[0][1]
        # Subsequent verified observations restore the normal comparison.
        await add(b"archive", 24, changed=False)
        await add(b"dashboard", 25)
        await delivered("The dashboard is open.")
        assert seen[1][0] == [b"archive", b"dashboard"] and "SILENT" in seen[1][1]
        assert s.last_description[2] == "The dashboard is open."
        await s.live_stop()

    monkeypatch.setattr(narration, "get_provider", lambda *_: Captions())
    monkeypatch.setattr(narration.ChangeNarrator, "delay", 0.01)
    monkeypatch.setattr(narration.ChangeNarrator, "interval", 0.01)
    monkeypatch.setattr(narration, "quick_read", AsyncMock())
    asyncio.run(run())


def test_spoken_numeric_prose_preserves_digits_and_never_promotes_a_command():
    from voice_station.brain.loop import _spoken_number

    assert _spoken_number("Say: 937") == "937"
    assert _spoken_number('Answer: "-003.75".') == "-003.75"
    for text in ("say 937", "Say: 1 to 5", "Say: click 1 2", 'Say: "17', "Answer: 1\nclick 1 2", "Say: 2%"):
        assert _spoken_number(text) == text


def test_previous_value_requires_evidence_of_a_predecessor():
    from voice_station.server.session import _missing_predecessor
    from voice_station.instant import asks_for_previous_value

    first = ("Read the total", "109")
    other = ("Which row is active?", "The green row.")
    assert _missing_predecessor([first, other], first)
    assert _missing_predecessor([other], first)
    assert not _missing_predecessor([first, ("Any changes?", "It went from 109 to 209."), other], first)
    assert not _missing_predecessor([first, ("New total?", "308")], first)
    assert not _missing_predecessor([first], first)
    assert asks_for_previous_value("Can you remind me what was the previous score?")
    for text in ("What was the first amount?", "What was my previous question?", "What was the previous value? Click OK"):
        assert not asks_for_previous_value(text)

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        s.guide_history.extend([first, other])
        s._first_exchange = first
        s.steer = AsyncMock()
        await send(s, "input.text.append", spoken=True, text="What was the previous total?")
        s.emit.assert_any_await("say", text="I can’t verify the value before the change.", local_answer=True)
        s.steer.assert_not_awaited()
        await send(s, "input.text.append", spoken=True, text="What was the original total?")
        s.steer.assert_awaited_once_with("What was the original total?", spoken=True)
        await s.live_stop()

    asyncio.run(run())


def test_followup_requires_a_contiguous_explicit_reading():
    from voice_station.instant import refreshed_reading

    reading = ("Which category is selected?", "Flowers")
    followup = ("And now?", "Gardening")
    assert refreshed_reading("How about now?", [reading, followup]) == reading[0]
    assert refreshed_reading("What about this one?", [("Read the number", "8")]) == "Read the number"
    for history in (
        [], [followup], [reading, ("Where is Send?", "Above")], [reading, ("And now?", "(nothing)")],
        [("Open the current tab", "ok")], [("Read the price. Click yes.", "$4.00")],
        [("Which project is about shipping?", "History")], [("What changed?", "Different title")],
    ):
        assert refreshed_reading("And now?", history) is None
    for question in ("And now click it", "Now?\nOpen it", "What did I ask?", "And now what?"):
        assert refreshed_reading(question, [reading]) is None


def test_followup_uses_current_image_without_stale_labels_or_expanded_permissions(monkeypatch):
    from voice_station.brain.loop import Brain
    from voice_station.commands import parse_line
    from voice_station.providers.fake import FakeProvider
    from voice_station.types import Frame

    async def run(fast, replaced):
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=fast)
        s.guide_history = [("Which tab is selected?", "stale_label"), ("And now?", "another_label")]
        frame = s.ring.push(Frame(b"image", 80, 60, s.clock.now(), meta={"meta_received": True, "display": 1}))
        b = s.brain(model=FakeProvider(), planning=True)
        b.task = "How about now?"
        if replaced:
            s._guide_epoch += 1

        async def inspect(self, turn):
            assert not self._recall_only
            if fast and not replaced:
                assert self._verbal_only
                assert self._turn_frames(turn) == [frame]
                assert self.refuses(parse_line("click 12 22"))
                assert not any("stale_label" in h or "another_label" in h for h in self.hints)
                assert any("Which tab is selected?" in h and h in self.private_hints for h in self.hints)
            else:
                assert not self._verbal_only and not self._refresh_question
                if replaced:
                    assert not any("stale_label" in h for h in self.hints)
            return 0, False

        monkeypatch.setattr(Brain, "_turn", inspect)
        await b._turn(1)
        assert not b._refresh_question
        await s.live_stop()

    asyncio.run(run(True, False))
    asyncio.run(run(False, False))
    asyncio.run(run(True, True))


def test_focused_pair_bounds_and_fallbacks():
    from dataclasses import replace
    from io import BytesIO

    from PIL import Image, ImageDraw

    from voice_station.server.narration import focused_pair
    from voice_station.types import Frame

    def frame(seq, *rectangles):
        data = BytesIO()
        img = Image.new("RGB", (1024, 810), "white")
        for rect in rectangles:
            ImageDraw.Draw(img).rectangle(rect, "navy")
        img.save(data, "JPEG")
        return Frame(data.getvalue(), 1024, 810, 1.0, seq=seq)

    first = frame(3)
    last = frame(9, (32, 322, 924, 483))
    pair = focused_pair(first, last, 576)
    assert pair and [view.seq for view in pair] == [3, 9]
    assert pair[0].width == pair[1].width == 576
    assert 135 < pair[0].height == pair[1].height < 230
    assert first.width == last.width == 1024
    for view, expected in zip(pair, ("white", "navy"), strict=True):
        image = Image.open(BytesIO(view.jpeg))
        assert image.size == (view.width, view.height)
        pixel = image.getpixel((image.width // 2, image.height // 2))
        assert pixel[0] > 230 if expected == "white" else pixel[0] < 30
    for other in (
        first, replace(last, width=1000), replace(last, jpeg=b"corrupt"),
        frame(4, (5, 6, 8, 11)), frame(5, (0, 0, 63, 63), (950, 720, 1023, 809)),
    ):
        assert focused_pair(first, other, 576) is None
    assert focused_pair(first, last, 1280) is None


def test_focused_pair_is_atomic_scoped_and_verbal_only():
    from io import BytesIO

    from PIL import Image, ImageDraw

    from voice_station.commands import parse_line
    from voice_station.providers.fake import FakeProvider
    from voice_station.types import Frame

    async def run(change):
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=True)
        b = s.brain(model=FakeProvider(), planning=True, compare_recent_screen=True)
        b.task = "What changed?"

        def push(color, display=1):
            image = Image.new("RGB", (1024, 810), "white")
            ImageDraw.Draw(image).rectangle((48, 239, 992, 478), color)
            jpeg = BytesIO()
            image.save(jpeg, "JPEG")
            return s.ring.push(Frame(jpeg.getvalue(), 1024, 810, s.clock.now(),
                                     meta={"meta_received": True, "display": display}))

        first, last = push("red"), push("blue")
        await b._prepare_images()
        assert b._focused_pair
        if change:
            latest = push("green", 2 if change == "scope" else 1)
            frames = b._turn_frames(1)
            assert frames[-1] is latest and all(f.width == 1024 for f in frames)
            if change == "scope":
                assert frames == [latest]
        else:
            frames = b._turn_frames(1)
            assert len(frames) == 2 and frames[0].height == frames[1].height < 320
            assert b.refuses(parse_line("point 100 200"))
            assert not b.refuses(parse_line('say "A change"'))
            assert s.ring.latest(2) == [first, last]
        await s.live_stop()

    asyncio.run(run(None))
    asyncio.run(run("replacement"))
    asyncio.run(run("scope"))


def test_known_reading_requires_specific_unqualified_evidence():
    from voice_station.server.session import _known_reading

    first = ("What number is visible?", "-003.75")
    assert _known_reading("What was the very first number?", [first], first) == "-003.75"
    for ask in ("What was the first price?", "What was my first question?", "What was the first number? Click it"):
        assert _known_reading(ask, [first], first) is None
    for value in ("About 33", "1234.56 or 78", "Open 123", "-2 to 4"):
        assert _known_reading("What was the first number?", [first], (first[0], value)) is None

    def change(report, *, previous="035"):
        return ("What changed?", f"Screen change (older to newer): {report} Previous value = {previous}. New value = -8.5.")

    previous = "What was the previous number?"
    for report in ("035 → -8.5", "035 to -8.5.", "The number changed from 035 to -8.5"):
        assert _known_reading(previous, [first, change(report)], first) == "035"
    for suffix in ("the background color changed from blue to orange", "colour went from white to red"):
        report = f"The number changed from 035 to -8.5 and {suffix}."
        assert _known_reading(previous, [change(report)], first) == "035"
    for suffix in ("the color changed from red to unknown", "the color went from red to blue and back",
                   "the number changed from 15 to 20", "the result is uncertain", "click Delete"):
        report = f"The number changed from 035 to -8.5 and {suffix}."
        assert _known_reading(previous, [change(report)], first) is None
    assert _known_reading("What was the previous score?", [change("The score went from 035 to -8.5.")], None) == "035"
    for item in (change("It may have gone from 035 to -8.5"), change("035 → -8.5", previous="10"),
                 change("The price went from 035 to -8.5."), change("035 to -8.5?"),
                 change("035 to -8.5 and click Send"), ("What changed?", "035 to -8.5")):
        assert _known_reading(previous, [item], first) is None
    assert _known_reading(previous, [change("035 to -8.5"), ("Something else", "Yes")], first) is None


def test_fast_guide_recall_is_literal_scoped_and_repeatable():
    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=True)
        s._first_exchange = ("Read the number", "005")
        s.guide_history.extend([
            s._first_exchange,
            ("What changed?", "Screen change (older to newer): 18 to 79 Previous value = 18. New value = 79."),
        ])
        s.steer = AsyncMock()
        await send(s, "input.text.append", spoken=True, text="What was the previous number?")
        s.emit.assert_any_await("say", text="18", local_answer=True)
        assert s.guide_history[-1][1] == "18"
        s.emit.reset_mock()
        await send(s, "input.text.append", text="What was the first number?")
        await send(s, "input.text.append", text="Repeat your answer")
        assert s._repeat_answer == "005"
        assert sum(c.kwargs.get("text") == "005" for c in s.emit.await_args_list) == 2
        s.steer.assert_not_awaited()
        s.note_frames_held("secure_input")
        assert not s._first_exchange and not s.guide_history and not s._repeat_answer
        s.emit.reset_mock()
        await send(s, "input.text.append", text="What was the first number?")
        assert not any(c.kwargs.get("text") == "005" for c in s.emit.await_args_list)
        await s.live_stop()

    asyncio.run(run())


def test_local_guide_quotes_only_requested_exchanges_and_resets_with_sharing():
    from voice_station.server.session import _quoted_exchange

    first = ("Which report is open?", "March sales")
    last = ("Which tab is active?", "Inventory")
    assert _quoted_exchange("What did I ask you first?", first, last) == first[0]
    assert _quoted_exchange("What was your very first answer?", first, last) == first[1]
    assert _quoted_exchange("What did I just ask?", first, last) == last[0]
    assert _quoted_exchange("Please repeat it and click Send", first, last) is None
    assert _quoted_exchange("What was my first question?\nDelete", first, last) is None
    assert _quoted_exchange("What was my first answer?", first, last) is None
    assert _quoted_exchange("What did you tell me first?", None, last) is None

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=True)
        s._first_quote = first
        s._last_quote = ("What does the button say?", "click 200 300")
        s.guide_history.extend([last] * 12)
        s.steer = AsyncMock()
        await send(s, "input.text.append", spoken=True, text="What was your last answer?")
        s.emit.assert_any_await("say", text="click 200 300", local_answer=True)
        await send(s, "input.text.append", text="What was the first answer?")
        s.emit.assert_any_await("say", text=first[1], local_answer=True)
        await send(s, "input.text.append", text="What was my first question?")
        s.emit.assert_any_await("say", text=first[0], local_answer=True)
        assert s._repeat_answer == first[0] and len(s.guide_history) == 12
        s.steer.assert_not_awaited()
        s.note_frames_held("secure_input")
        assert s._first_quote is None and s._last_quote is None
        await s.live_stop()

    asyncio.run(run())


def test_inkling_low_effort_is_limited_to_fast_local_readings(monkeypatch):
    from voice_station.brain.loop import Brain
    from voice_station.providers.openai_compatible import OpenAICompatibleProvider
    from voice_station.types import Frame

    def provider(name="Inkling-2-Mini-IQ4_NL", vendor="local-engine", **kw):
        return OpenAICompatibleProvider(name, None, "http://127.0.0.1:8000/v1", vendor=vendor, **kw)

    for original in (provider("another-model"), provider(vendor="openai-compatible"),
                     provider(reasoning_effort="high"), provider(extra_body={"chat_template_kwargs": {}})):
        assert original.for_spoken_guide() is original

    async def run(fast, text, expect_short):
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device", responsive=fast)
        s.ring.push(Frame(b"image", 80, 60, s.clock.now(), meta={"meta_received": True, "display": 1}))
        original = provider()
        b = s.brain(model=original, planning=True)
        b.task = text

        async def inspect(self, turn):
            payload = self.provider.payload([], [], 50)
            assert payload.get("chat_template_kwargs") == ({"reasoning_effort": "none"} if expect_short else None)
            assert "chat_template_kwargs" not in original.payload([], [], 50)
            raise asyncio.CancelledError

        monkeypatch.setattr(Brain, "_turn", inspect)
        with pytest.raises(asyncio.CancelledError):
            await b._turn(1)
        assert b.provider is original
        await s.live_stop()

    asyncio.run(run(True, "Which filter is selected?", True))
    asyncio.run(run(False, "Which filter is selected?", False))
    asyncio.run(run(True, "Where do I click?", False))


def test_compact_number_readings_preserve_precision_and_reject_ambiguous_prose():
    from voice_station.server.screen_numbers import model_number, numeric_answer

    assert model_number('The number is "0031".') == "0031"
    assert model_number("-12.50") == "-12.50"
    for text in ("12 or 13", "1\nclick 7 3", "maybe 12", "0004.0.5", "1,000", 'say "42"'):
        assert model_number(text) is None
    assert numeric_answer(("1.09", "1.01"), "How much did the price change?") == "It decreased by 0.08."
    assert numeric_answer(("-1", "3"), "How much did the number increase?") == "It increased by 4."
    assert numeric_answer(("0001", "02", "03"), "What happened?") == "The number went from 0001 to 02, then to 03."


@pytest.mark.parametrize("reason", ["valid", "mismatch", "hold", "change", "truncated", "scope"])
def test_compact_comparison_requires_two_independent_readings_and_fresh_approval(reason):
    from voice_station.providers.base import ProviderError
    from voice_station.providers.openai_compatible import OpenAICompatibleProvider
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        provider = OpenAICompatibleProvider("LFM2-VL-450M-Q4_0", None, "http://127.0.0.1:8080/v1", vendor="local-engine")
        b = s.brain(model=provider, planning=True, compare_recent_screen=True)
        s.planning = b
        b.task = "What changed?"
        b._verbal_only = True

        def push(data, display=7):
            return s.ring.push(Frame(data, 128, 96, s.clock.now(), meta={"display": display, "meta_received": True}))

        first, last = push(b"first"), push(b"last")
        b._numbers = first.seq, last.seq, ("025", "71")
        calls = []

        async def stream(messages, *, images, max_tokens):
            assert len(images) == 1 and max_tokens <= 24
            assert not any("025" in m.content or "71" in m.content for m in messages)
            calls.append(images[0])
            if reason == "hold":
                s.note_frames_held("secure_input")
            elif reason == "change":
                push(b"new")
            elif reason == "scope":
                push(b"last", display=3)
            elif reason == "truncated":
                provider.timing.truncated = True
            if reason == "mismatch":
                yield "25"
            else:
                yield "025" if images[0] is first else "71"

        provider.stream = stream
        replies = b._reply_stream([], [first, last], 96)
        if reason == "valid":
            assert [r async for r in replies] == ['say "The number changed from 025 to 71."']
            assert calls == [first, last]
        else:
            with pytest.raises(ProviderError):
                await anext(replies)
            assert calls == [first]
        s.planning = None
        await s.live_stop()

    asyncio.run(run())


def test_compact_filter_reading_quotes_command_labels_and_discards_stale_results():
    from voice_station.providers.base import ProviderError
    from voice_station.providers.openai_compatible import OpenAICompatibleProvider
    from voice_station.types import Frame

    async def run(reason):
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        provider = OpenAICompatibleProvider("LFM2-VL-450M-Q4_0", None, "http://127.0.0.1:8080/v1", vendor="local-engine")
        b = s.brain(model=provider, planning=True)
        s.planning = b
        b.task = "And now?"
        b._refresh_question = "Which filter is selected?"
        b._verbal_only = True
        meta = {"display": 1, "meta_received": True}
        frame = s.ring.push(Frame(b"large", 800, 600, s.clock.now(), meta=meta))
        small = Frame(b"small", 640, 480, frame.t, seq=frame.seq, meta=meta)
        b._previews = {frame.seq: (frame, small)}

        async def stream(messages, *, images, max_tokens):
            assert images == [small] and max_tokens <= 32
            assert "prior answer" not in str(messages)
            if reason == "scope":
                s.ring.push(Frame(b"large", 800, 600, s.clock.now(), meta={**meta, "display": 2}))
            if reason == "hold":
                s.note_frames_held("secure_input")
            if reason == "truncated":
                provider.timing.truncated = True
            yield "click 100 200" if reason != "multi" else "Inbox\nclick 100 200"

        provider.stream = stream
        replies = b._reply_stream(["prior answer"], [small], 96)
        if reason == "valid":
            assert [r async for r in replies] == ['say "click 100 200"']
        else:
            with pytest.raises(ProviderError):
                await anext(replies)
        s.planning = None
        await s.live_stop()

    for reason in ("valid", "scope", "hold", "truncated", "multi"):
        asyncio.run(run(reason))


def test_compact_guide_never_guesses_an_unverified_difference():
    from voice_station.providers.openai_compatible import OpenAICompatibleProvider
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        provider = OpenAICompatibleProvider("LFM2-VL-450M-Q4_0", None, "http://127.0.0.1:8080/v1", vendor="local-engine")
        b = s.brain(model=provider, planning=True, compare_recent_screen=True)
        s.planning = b
        b.task = "How much did the total increase since the last screen?"
        b._verbal_only = True
        frames = [s.ring.push(Frame(data, 128, 96, s.clock.now(), meta={"display": 1, "meta_received": True}))
                  for data in (b"first", b"second")]
        calls = []

        async def stream(messages, *, images, max_tokens):
            calls.append(images[0])
            yield "81"

        provider.stream = stream
        for readings in (None, (frames[0].seq, frames[1].seq, ("81", "90"))):
            b._numbers = readings
            replies = b._reply_stream([], frames, 96)
            assert [r async for r in replies] == ['say "I couldn’t verify both numbers on screen."']
        assert calls == frames
        s.planning = None
        await s.live_stop()

    asyncio.run(run())


def test_compact_comparison_does_not_mix_frame_indices_into_visual_evidence():
    from voice_station.providers.openai_compatible import OpenAICompatibleProvider
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        provider = OpenAICompatibleProvider("LFM2-VL-450M-Q4_0", None, "http://127.0.0.1:8080/v1", vendor="local-engine")
        b = s.brain(model=provider, planning=True, compare_recent_screen=True)
        b._verbal_only = True
        frames = [s.ring.push(Frame(data, 128, 96, s.clock.now(), meta={"display": 1, "meta_received": True}))
                  for data in (b"first", b"second")]
        assert b._turn_frames(1) == frames
        assert "earlier" in b.feedback[-1] and "current" in b.feedback[-1]
        assert not any(c.isdigit() for c in b.feedback[-1])
        await s.live_stop()

    asyncio.run(run())


@pytest.mark.parametrize("question", ["What number do you see?", "Read the number.", "Read the number, say only digits."])
def test_compact_current_number_does_not_reuse_prior_answer(question):
    from voice_station.providers.openai_compatible import OpenAICompatibleProvider
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        provider = OpenAICompatibleProvider("LFM2-VL-450M-Q4_0", None, "http://127.0.0.1:8080/v1", vendor="local-engine")
        b = s.brain(model=provider, planning=True)
        s.planning = b
        b.task = question
        b._verbal_only = True
        meta = {"display": 1, "meta_received": True}
        frame = s.ring.push(Frame(b"current", 800, 600, s.clock.now(), meta=meta))

        async def stream(messages, *, images, max_tokens):
            assert images == [frame] and max_tokens <= 24
            assert "109" not in str(messages)
            yield "208"

        provider.stream = stream
        replies = b._reply_stream(["Prior answer 109"], [frame], 96)
        assert [r async for r in replies] == ['say "208"']
        s.planning = None
        await s.live_stop()

    asyncio.run(run())


@pytest.mark.parametrize("case", ["focused", "changed"])
def test_compact_filter_uses_original_and_rechecks_after_crop(monkeypatch, case):
    from voice_station.providers.base import ProviderError
    from voice_station.providers.openai_compatible import OpenAICompatibleProvider
    from voice_station.server import filter_reading
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        provider = OpenAICompatibleProvider("LFM2-VL-450M-Q4_0", None, "http://127.0.0.1:8080/v1", vendor="local-engine")
        b = s.brain(model=provider, planning=True)
        s.planning = b
        b.task = "Which filter is selected?"
        b._verbal_only = True
        meta = {"display": 1, "meta_received": True}
        frame = s.ring.push(Frame(b"large", 800, 600, s.clock.now(), meta=meta))
        small = Frame(b"small", 640, 480, frame.t, seq=frame.seq, meta=meta)
        crop = Frame(b"button", 140, 50, frame.t, seq=frame.seq, meta=meta)
        b._previews = {frame.seq: (frame, small)}

        def focus(image):
            assert image is frame
            if case == "changed":
                s.ring.push(Frame(b"new", 800, 600, s.clock.now(), meta=meta))
            return crop

        async def stream(messages, *, images, max_tokens):
            assert case == "focused" and images == [crop]
            yield "All"

        monkeypatch.setattr(filter_reading, "filter_crop", focus)
        provider.stream = stream
        replies = b._reply_stream([], [small], 96)
        if case == "changed":
            with pytest.raises(ProviderError):
                await anext(replies)
        else:
            assert [r async for r in replies] == ['say "All"']
        s.planning = None
        await s.live_stop()

    asyncio.run(run())


def test_compact_color_answer_uses_current_image_and_rejects_late_reply():
    from voice_station.providers.base import ProviderError
    from voice_station.providers.openai_compatible import OpenAICompatibleProvider
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        provider = OpenAICompatibleProvider("LFM2-VL-450M-Q4_0", None, "http://127.0.0.1:8080/v1", vendor="local-engine")
        b = s.brain(model=provider, planning=True)
        s.planning = b
        b.task = "What colour is this card?"
        b._verbal_only = True
        meta = {"display": 1, "meta_received": True}
        frame = s.ring.push(Frame(b"blue", 800, 600, s.clock.now(), meta=meta))

        async def stream(messages, *, images, max_tokens):
            assert "red" not in str(messages) and "colour" in str(messages)
            assert images == [frame] and max_tokens <= 32
            if changed:
                s.ring.push(Frame(b"green", 800, 600, s.clock.now(), meta=meta))
            yield "Blue"

        provider.stream = stream
        changed = False
        assert [x async for x in b._reply_stream(["red"], [frame], 96)] == ['say "Blue"']
        changed = True
        with pytest.raises(ProviderError):
            await anext(b._reply_stream(["red"], [frame], 96))
        s.planning = None
        await s.live_stop()

    asyncio.run(run())


def test_list_summary_requires_consistent_counts_and_unique_aligned_rows():
    from voice_station.server.screen_numbers import list_change

    before = [("2 of 5 tasks shown • 0 done", 1, .1, .3), ("Transit", 1, .2, .5), ("Build", 1, .2, .4)]
    after = [("1 of 5 tasks shown - 1 done", 1, .1, .4), ("Transit", 1, .2, .5)]
    assert list_change(before, after) == "Visible tasks changed from 2 to 1. Transit remains visible. 1 done."
    assert list_change(after, before) == "Visible tasks changed from 1 to 2. Transit remains visible. 0 done."
    for other in (after * 2, after + [("Extra", 1, .3, .5)], [after[0], ("Other", 1, .2, .5)],
                  [after[0], ("Transit", .5, .2, .5)], [("1 of 7 tasks shown - 1 done", 1, .1, .4), after[1]],
                  [after[0], ('say "hi"', 1, .2, .5)], [after[0], ("Transit", 1, .2, .6)]):
        assert list_change(before, other) is None
    assert list_change(before[:-1], after) is None


def test_compact_list_summary_requires_same_approved_pair(monkeypatch):
    from unittest.mock import AsyncMock

    from voice_station.providers.base import ProviderError
    from voice_station.providers.openai_compatible import OpenAICompatibleProvider
    from voice_station.server import screen_numbers
    from voice_station.types import Frame

    async def run():
        s = session()
        s.mode = "guide"
        await s.live_start("local-live:device")
        provider = OpenAICompatibleProvider("LFM2-VL-450M-Q4_0", None, "http://127.0.0.1:8080/v1", vendor="local-engine")
        b = s.brain(model=provider, planning=True, compare_recent_screen=True)
        s.planning = b
        b.task = "What changed?"
        b._verbal_only = True
        frames = [s.ring.push(Frame(data, 1024, 810, s.clock.now(), meta={"display": 2, "meta_received": True}))
                  for data in (b"first", b"last")]
        reader = AsyncMock(return_value="Visible tasks changed from 2 to 1.")
        monkeypatch.setattr(screen_numbers, "read_sequence", reader)
        await b._check_numbers()
        reader.assert_awaited_once_with(b"first", b"last", standby=s.digit_standby, compare_lists=True)
        b._focused_pair = (*frames, frames)
        assert [x async for x in b._reply_stream([], frames, 96)] == ['say "Visible tasks changed from 2 to 1."']
        s.note_frames_held("secure_input")
        with pytest.raises(ProviderError):
            await anext(b._reply_stream([], frames, 96))
        s.planning = None
        await s.live_stop()

    asyncio.run(run())
