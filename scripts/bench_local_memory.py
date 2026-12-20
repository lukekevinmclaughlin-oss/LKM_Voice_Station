"""macOS local vision screen probe. Run once per model for independent peak RSS.

Uses synthetic images and the Voice Station streaming provider. No desktop,
microphone, downloaded weights or user configuration are accessed implicitly.
"""

import argparse
import asyncio
import io
import os
import resource
import secrets
import socket
import statistics
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

from voice_station.providers.openai_compatible import OpenAICompatibleProvider
from voice_station.types import Frame, Message


def card(n, active):
    im = Image.new("RGB", (780, 420), "white")
    dr = ImageDraw.Draw(im)

    def label(x, y, t, z, c="black"):
        dr.text((x, y), t, font=ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", z), fill=c)

    label(40, 25, "Projects", 34)
    for i, t in enumerate(["All", "Starred", "Archived"]):
        x = 40 + 200 * i
        if t == active:
            dr.rounded_rectangle((x, 106, x + 176, 168), 15, fill="#1555ed")
        label(x + 20, 120, t, 26, "white" if t == active else "black")
    label(40, 220, "Pending reviews", 30)
    label(40, 286, str(n), 70)
    b = io.BytesIO()
    im.save(b, "JPEG", quality=90)
    return Frame(b.getvalue(), 780, 420, 0.0)


async def run(engine, rounds):
    a, b, c = card(438, "All"), card(762, "Starred"), card(284, "Archived")
    tests = [("What is the number of pending reviews?", [i], str(n)) for i, n in zip([a, b, c], [438, 762, 284])]
    tests.extend([("Which filter is selected?", [i], t) for i, t in zip([b, c, a], ["Starred", "Archived", "All"])])
    tests.extend(
        [
            ("How many reviews were pending in the first image?", [a, b], "438"),
            ("How many reviews are pending in the second image?", [a, b], "762"),
        ]
    )
    times = []
    passed = 0
    for q, images, want in tests * rounds:
        start = time.monotonic()
        parts = []
        async for part in engine.stream(
            [Message("user", q + " Return only the answer.")], images=images, max_tokens=30
        ):
            if not parts:
                times.append(time.monotonic() - start)
            parts.append(part)
        ans = "".join(parts).strip().rstrip(".")
        passed += ans.casefold() == want.casefold()
        print(want, repr(ans), round(times[-1], 3) if parts else None, flush=True)
    print(
        "exact",
        passed,
        rounds * len(tests),
        "median TTFT",
        round(statistics.median(times), 3) if times else None,
        flush=True,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    parser.add_argument("projector", type=Path)
    parser.add_argument("--context", type=int, default=4096)
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--cache-mib", type=int, default=128, help="Use -1 for the server default")
    args = parser.parse_args()
    if sys.platform != "darwin" or args.context < 2048 or args.rounds < 1 or args.cache_mib < -1:
        parser.error("Requires macOS, context >= 2048, rounds >= 1 and cache >= -1")
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    key = secrets.token_urlsafe(24)
    url = f"http://127.0.0.1:{port}"
    engine = OpenAICompatibleProvider("probe", key, url + "/v1", vendor="local-engine", extra_body={"temperature": 0})
    env = {k: os.environ[k] for k in ("PATH", "HOME", "TMPDIR", "LANG") if k in os.environ}
    env.update(LLAMA_API_KEY=key, LLAMA_ARG_OFFLINE="1")
    if args.cache_mib >= 0:
        env["LLAMA_ARG_CACHE_RAM"] = str(args.cache_mib)
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    request = urllib.request.Request(url + "/health", headers={"Authorization": "Bearer " + key})
    p = subprocess.Popen(
        [
            "llama-server",
            "--model",
            str(args.model.resolve(strict=True)),
            "--mmproj",
            str(args.projector.resolve(strict=True)),
            "--host",
            "127.0.0.1",
            "--port",
            str(port),
            "--parallel",
            "1",
            "--ctx-size",
            str(args.context),
            "--alias",
            "probe",
        ],
        env=env,
    )
    try:
        deadline = time.monotonic() + 60
        while time.monotonic() < deadline:
            if p.poll() is not None:
                raise RuntimeError("Model server exited during startup")
            try:
                with opener.open(request, timeout=1):
                    break
            except OSError:
                time.sleep(0.2)
        else:
            raise TimeoutError("Model failed to load")
        asyncio.run(run(engine, args.rounds))
    finally:
        p.terminate()
        try:
            p.wait(5)
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait()
        print("server peak RSS MiB", round(resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1048576, 1))


if __name__ == "__main__":
    main()
