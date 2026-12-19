"""Private-mode macOS smoke tests. Run via e2e_guide.sh or e2e_background.sh.

The only application we control is a FixtureApp we own. Confirm its window
geometry independently before any action. Never persist a captured frame.
"""

import base64
import json
import os
import re
import subprocess
import sys
import time
from contextlib import contextmanager
from io import BytesIO
from pathlib import Path

import Quartz
from AppKit import NSWorkspace
from brain_ctl import call
from PIL import Image

from voice_station.privacy import lit_outside_rects

ROOT = Path(__file__).resolve().parents[2]
BUILD = Path(os.environ.get("VOICE_STATION_BUILD_OUT", ROOT / "app/build")).resolve()
CLIENT = BUILD / "voice-station-client"
FIXTURE = BUILD / "FixtureApp.app/Contents/MacOS/FixtureApp"


@contextmanager
def process(args, **options):
    child = subprocess.Popen(args, **options)
    try:
        yield child
    finally:
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=4)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()


def probe(command, element):
    args = [CLIENT, command, "--app", "FixtureApp", "--id", element]
    if command == "locate":
        args.append("--in-app-frame")
    return subprocess.check_output(args, timeout=8, text=True).strip()


def front():
    return NSWorkspace.sharedWorkspace().frontmostApplication().processIdentifier()


def verify_capture(pid, log, jpeg):
    # The search field and button centers alone underestimate the window
    # height at 2x. Map the actual window-server rect into the reported crop.
    matches = re.findall(r"capture region (-?\d+),(-?\d+) (\d+)x(\d+)pt", log)
    if not matches or "Private mode, only FixtureApp" not in log:
        raise RuntimeError("No private capture mapping")
    ox, oy, rw, rh = map(int, matches[-1])
    with Image.open(BytesIO(jpeg)) as image:
        sx, sy = image.width / rw, image.height / rh
    bounds = []
    for window in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly, 0):
        if window["kCGWindowOwnerPID"] != pid or window["kCGWindowLayer"] != 0:
            continue
        b = window["kCGWindowBounds"]
        if b["Width"] == 420 and 340 <= b["Height"] <= 400:
            bounds.append(
                [round((b["X"] - ox) * sx), round((b["Y"] - oy) * sy), round(b["Width"] * sx), round(b["Height"] * sy)]
            )
    if len(bounds) != 1:
        raise RuntimeError("Cannot verify the test window")
    fraction = lit_outside_rects(jpeg, bounds, pad=2)
    if fraction > 0.005:
        raise RuntimeError(f"Outside the test window, {fraction:.2%} of sampled pixels are lit")
    print(f"FixtureApp bounds {bounds[0]} in the sample · {fraction:.2%} lit outside")


def check_guide(log):
    point = re.search(r'guide point at ([\d.-]+),([\d.-]+).*label "Search here"', log)
    landed = re.search(r'overlay landed at ([\d.-]+),([\d.-]+).*"Search here"', log)
    if not point or not landed or "via=overlay id=search-field" not in log:
        raise RuntimeError("Guide did not point to the search field with its label")
    if any(abs(float(a) - float(b)) > 1 for a, b in zip(point.groups(), landed.groups())):
        raise RuntimeError("Guide missed by more than one point")
    if re.search(r"cmd \S+ (ok|FAIL) (click|type) ", log):
        raise RuntimeError("Guide sent an acting command")
    if probe("read", "search-field") or probe("read", "result-label") != "No search yet":
        raise RuntimeError("Guide changed the test app")
    print("Guide landed at", landed.groups(), "and left the form unchanged")


def run(mode):
    if mode not in ("guide", "background"):
        raise ValueError(mode)
    if subprocess.run(["pgrep", "-x", "FixtureApp"], stdout=subprocess.DEVNULL).returncode != 1:
        raise RuntimeError("A FixtureApp instance may already be running")
    logdir = Path(os.getenv("E2E_LOG", ROOT / ".scratch" / f"e2e-{mode}")).resolve()
    logdir.mkdir(parents=True, exist_ok=True)
    env = {k: os.environ[k] for k in ("PATH", "HOME", "TMPDIR", "LANG", "PYTHONPATH") if k in os.environ}
    reply = logdir / "script.txt"
    env.update(
        VOICE_STATION_DATA_DIR=str(logdir / "data"),
        XDG_CONFIG_HOME=str(logdir / "config"),
        VOICE_STATION_FAKE_SCRIPT_FILE=str(reply),
    )
    with process([FIXTURE], env=env) as fixture:
        time.sleep(2)
        field = probe("locate", "search-field")
        button = probe("locate", "search-button")
        if fixture.poll() is not None or front() == fixture.pid or probe("read", "result-label") != "No search yet":
            raise RuntimeError("Background fixture unavailable")
        x, y = map(int, field.split())
        reply.write_text(
            f'say "Find the search field"\npoint {x + 4} {y} "Search here"\nclick {x + 4} {y}\ntype "Jev"\n'
        )
        args = [
            sys.executable,
            "-m",
            "voice_station",
            "serve",
            "--provider",
            "fake:scripted",
            "--decider",
            "local",
            "--stt",
            "off",
            "--port",
            os.getenv("E2E_PORT", "0"),
            "--only-named-hosted",
        ]
        with (
            (logdir / "brain.log").open("w") as err,
            process(args, env=env, stdout=subprocess.PIPE, stderr=err) as brain,
        ):
            for line in brain.stdout:
                if line.startswith(b"{"):
                    ready = json.loads(line)
                    if ready.get("event") == "ready" and ready.get("host") == "127.0.0.1":
                        break
            else:
                raise RuntimeError("The isolated local service did not start")
            socket = ready["control_socket"]
            flags = ["--overlay", "--text", "Where is the search field?"] if mode == "guide" else []
            args = [
                CLIENT,
                "connect",
                "--brain",
                ready["ws_url"],
                "--mode",
                mode,
                "--target-app",
                "FixtureApp",
                "--capture",
                "app",
                "--once",
                "20",
                *flags,
            ]
            logfile = logdir / "voice-station-client.log"
            before = front()
            with logfile.open("w") as out, process(args, env=env, stdout=out, stderr=subprocess.STDOUT) as client:
                time.sleep(2.5)
                if client.poll() is not None or brain.poll() is not None:
                    raise RuntimeError(f"Connection failed. See {logfile}")
                sample = call("observe", socket_path=socket)
                jpeg = base64.b64decode(sample["value"]["jpeg"])
                verify_capture(fixture.pid, logfile.read_text(), jpeg)
                if mode == "guide":
                    time.sleep(4)
                    check_guide(logfile.read_text())
                else:
                    if fixture.poll() is not None or front() == fixture.pid:
                        raise RuntimeError("Fixture target changed")
                    result = call("act", socket_path=socket, lines=["click " + field, 'type "Jev"', "click " + button])
                    time.sleep(1)
                    if "error" in result or probe("read", "result-label") != "Results for Jev":
                        raise RuntimeError("Background search failed")
                    print("Read back Results for Jev")
                if front() != before:
                    raise RuntimeError("The foreground app changed")
    print("PASS", mode)


if __name__ == "__main__":
    run(sys.argv[1])
