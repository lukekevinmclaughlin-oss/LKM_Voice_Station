import asyncio
from types import SimpleNamespace

from voice_station.capture import ring as ring_module
from voice_station.types import Frame


def test_frame_wait_uses_the_remaining_deadline_instead_of_a_full_poll(monkeypatch):
    ring = ring_module.FrameRing()
    now = 0.0
    calls = []

    async def sleep(seconds):
        nonlocal now
        calls.append(seconds)
        now += seconds
        if now >= 1.0:
            ring.push(Frame(b"", 1, 1, now))

    loop = SimpleNamespace(time=lambda: now)
    monkeypatch.setattr(ring_module, "asyncio", SimpleNamespace(get_running_loop=lambda: loop, sleep=sleep))

    assert asyncio.run(ring.wait_for(lambda frame: True, timeout=0.25, poll=1.0)) is None
    assert calls == [0.25]


def test_repeated_displays_share_pixels_but_keep_observations_independent():
    ring = ring_module.FrameRing(4)
    for i, pixel in enumerate([1, 2, 1, 2]):
        ring.push(Frame(bytes([pixel]) * 10000, 100, 100, float(i), meta={"observation": i}))
    a, b, c, d = ring.latest(4)
    assert a.jpeg is c.jpeg and b.jpeg is d.jpeg and a.jpeg != b.jpeg
    assert [f.seq for f in ring.latest(4)] == [1, 2, 3, 4]
    c.meta.clear()
    assert a.meta == {"observation": 0} and a.t != c.t
    edited = ring.push(Frame(d.jpeg[:-1] + b"x", 100, 100, 4))
    assert edited.jpeg != d.jpeg and ring.changes == 5
    mutable = bytearray(edited.jpeg)
    ring.push(Frame(mutable, 100, 100, 5))
    frozen = ring.push(Frame(bytes(mutable), 100, 100, 6))
    mutable[0] = 9
    assert frozen.jpeg == edited.jpeg
