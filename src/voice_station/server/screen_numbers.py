"""Optional, local count and digit reading for questions about a numerical screen change.

The one to three JPEGs are already approved for this turn. A short-lived worker reads
them from a pipe. Never write screenshots or recognized text to a file.
"""
import asyncio
import re
import subprocess
import sys


def single_number(lines):
    """Only one unambiguous stand-alone number. Never pass arbitrary OCR text."""
    if len(lines) != 1:
        return None
    text, confidence = lines[0]
    if confidence >= 0.5 and re.fullmatch(r"-?[0-9]{1,12}(?:\.[0-9]{1,6})?", text):
        return text
    return None


def model_number(answer):
    """Only unqualified literal transcriptions count as a second reading."""
    match = re.fullmatch(
        r'(?:(?:the )?number(?: (?:on the card|shown|displayed))? is |answer: )?'
        r'("?)(-?[0-9]{1,12}(?:\.[0-9]{1,6})?)\1[.]?', answer.strip(), re.IGNORECASE
    )
    return match[2] if match else None


def numeric_answer(values, question):
    """Format only fully corroborated readings. Use exact decimal arithmetic."""
    from decimal import Decimal

    if len(values) == 1:
        return values[0]
    if len(values) == 3:
        return f"The number went from {values[0]} to {values[1]}, then to {values[2]}."
    before, after = values
    if "how much did the " in " ".join(question.casefold().split()):
        delta = Decimal(after) - Decimal(before)
        if not delta:
            return "The number stayed the same."
        direction = "increased" if delta > 0 else "decreased"
        return f"It {direction} by {abs(delta):f}."
    return f"The number changed from {before} to {after}."


_LIST_CANDIDATE = object()
_COUNT = re.compile(
    r"([1-9]\d{0,3}) of ([1-9]\d{0,3}) ([a-z]{2,24}) (?:shown|visible|displayed)"
    r"\s*[-–·•|]\s*(\d{1,4}) ([a-z]{2,24})", re.ASCII | re.I,
)


def list_change(before, after):
    """Require matching counters, a repeated column and one stable row title.
    Vision uses normalized coordinates measured from the lower left.
    """
    counts = []
    for lines in (before, after):
        found = [(m, x, y) for text, confidence, x, y in lines if (m := _COUNT.fullmatch(text))
                 and confidence >= 0.8]
        if len(found) != 1:
            return None
        m, x, y = found[0]
        if max(int(m[1]), int(m[4])) > int(m[2]):
            return None
        counts.append((int(m[1]), x, y, (m[2], m[3], m[5]), int(m[4])))
    (a, x, y, key, _), (b, u, v, other, new) = counts
    if key != other or abs(x - u) > 0.02 or min(a, b) != 1 or not 2 <= max(a, b) <= 12:
        return None
    pitch = (v - y) / (a - b)
    if not 0.04 <= pitch <= 0.25:
        return None

    # Look just above each footer for each row, rejecting multiple columns.
    def titles(lines, count, left, bottom):
        names = []
        for i in reversed(range(count)):
            row = [(text, cx) for text, confidence, cx, cy in lines
                   if 0.75 < (cy - bottom) / pitch - i < 1.15 and left - 0.01 <= cx <= left + 0.3
                   and confidence >= 0.8 and re.fullmatch(r"[A-Za-z][A-Za-z0-9 -]{1,39}", text)]
            if len(row) != 1:
                return None
            names.append(row[0])
        if len({name for name, _ in names}) != count or any(abs(cx - names[0][1]) > 0.02 for _, cx in names):
            return None
        return names[0]

    first, last = titles(before, a, x, y), titles(after, b, u, v)
    if not first or not last or first[0] != last[0] or abs(first[1] - last[1]) > 0.02:
        return None
    return f"Visible {key[1]} changed from {a} to {b}. {first[0]} remains visible. {new} {key[2]}."


def _read(jpeg, *, compare=False, layout=False):
    # The existing macOS runtime bundles PyObjC. Use native collections so
    # a Vision worker thread never needs Python to access the request array.
    import objc
    from Foundation import NSArray, NSData, NSDictionary

    with objc.autorelease_pool():
        request = objc.lookUpClass("VNRecognizeTextRequest").alloc().init()
        request.setRecognitionLevel_(0 if layout else 1)  # VNRequestTextRecognitionLevelFast
        request.setUsesLanguageCorrection_(False)
        data = NSData.dataWithBytes_length_(jpeg, len(jpeg))
        handler = objc.lookUpClass("VNImageRequestHandler").alloc().initWithData_options_(data, NSDictionary.dictionary())
        if not handler.performRequests_error_(NSArray.arrayWithObject_(request), objc.NULL):
            return None
        observations = request.results()
        if not observations or len(observations) > 80:
            return None
        if layout or (compare and len(observations) > 1):
            lines = [(str(c.string()), c.confidence(), o.boundingBox().origin.x, o.boundingBox().origin.y)
                     for o in observations for c in o.topCandidates_(1)]
            if layout:
                return lines
            # Fast scan only gates a second, accurate reading in this worker.
            if any(re.search(r"\bof [0-9]+ [a-z]+ (shown|visible|displayed)\b", t, re.I) for t, *_ in lines):
                return _LIST_CANDIDATE
            return None
        if len(observations) != 1:
            return None
        return single_number([(str(c.string()), c.confidence()) for c in observations[0].topCandidates_(1)])


def _worker():
    import objc

    objc.loadBundle("Vision", {}, bundle_path="/System/Library/Frameworks/Vision.framework", scan_classes=False)
    previous = None
    for i in range(3):
        header = sys.stdin.buffer.read(4)
        compare = i == 0 and header == b"LIST"
        size = int.from_bytes(sys.stdin.buffer.read(4) if compare else header, "big")
        if not 0 < size <= 8_000_000:
            return
        jpeg = sys.stdin.buffer.read(size)
        number = _read(jpeg, compare=compare, layout=previous is not None)
        if number is _LIST_CANDIDATE:
            # Drop the fast request and native buffers before loading accurate OCR.
            number = _read(jpeg, layout=True)
        del jpeg
        if isinstance(number, list):
            if previous is None:
                previous = number
                continue
            if description := list_change(previous, number):
                print(description)
            return
        if number is None:
            return
        print(number)


class StandbyReader:
    """Preload Vision in one empty child. A child exits after its first request."""

    def __init__(self, *, idle_seconds=30):
        self.idle_seconds = idle_seconds
        self.read_budget = 1.5
        self.child = None
        self.launch = None
        self.closed = False
        self.timer = None
        self.retiring = set()

    def prime(self):
        if self.closed or self.launch or self.child or sys.platform != "darwin" or getattr(sys, "frozen", False):
            return
        self.launch = asyncio.create_task(self._start())

    async def _start(self):
        try:
            self.child = await _launch()
            self.timer = asyncio.get_running_loop().call_later(self.idle_seconds, self._discard)
        except (OSError, RuntimeError, subprocess.SubprocessError):
            pass
        finally:
            self.launch = None
            if self.closed:
                self._discard()

    def _discard(self):
        if self.timer:
            self.timer.cancel()
            self.timer = None
        if self.child:
            task = asyncio.create_task(_retire(self.child))
            self.child = None
            self.retiring.add(task)
            task.add_done_callback(self.retiring.discard)

    def take(self):
        child, self.child = self.child, None
        self._discard()
        return child if child and child.returncode is None else None

    async def close(self):
        self.closed = True
        if self.launch:
            await self.launch
        self._discard()
        if self.retiring:
            await asyncio.gather(*self.retiring)


async def _retire(child):
    if child.returncode is None:
        try:
            child.kill()
        except ProcessLookupError:
            pass
    await child.wait()


async def _launch():
    return await asyncio.create_subprocess_exec(
        sys.executable,
        "-I",
        "-B",
        __file__,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env={},
    )


async def read_pair(before, after, *, standby=None):
    return await read_sequence(before, after, standby=standby)


async def read_sequence(*pictures, standby=None, compare_lists=False):
    """Fail open to ordinary vision reasoning if the local check is unavailable."""
    if sys.platform != "darwin" or getattr(sys, "frozen", False) or not sys.executable:
        return None
    if len(pictures) not in (1, 2, 3) or not all(0 < len(jpeg) <= 8_000_000 for jpeg in pictures):
        return None
    # Join headers and buffers once. Concatenating each pair first kept two
    # copies of every image alive during a multiple-screen comparison.
    parts = [b"LIST"] if compare_lists else []
    for jpeg in pictures:
        parts.extend((len(jpeg).to_bytes(4, "big"), jpeg))
    data = b"".join(parts)
    try:
        # A standby process has never received pixels. Even on cancellation,
        # the worker that saw this request can never serve another one.
        # Vision reads the frames serially. Bound the total, while allowing
        # additional frames their own processing time under CPU contention.
        budget = standby.read_budget if standby else 1.5
        async with asyncio.timeout(budget + 0.6 * (len(pictures) - 1)):
            child = (standby and standby.take()) or await _launch()
            try:
                output, _ = await child.communicate(data)
            finally:
                await _retire(child)
            if child.returncode:
                return None
            if standby:
                standby.prime()
        lines = output.decode("ascii").splitlines()
        if compare_lists and len(lines) == 1 and re.fullmatch(r"Visible [a-zA-Z0-9 .-]{1,160}", lines[0]):
            return lines[0]
        if len(lines) == len(pictures) and all(single_number([(line, 1)]) for line in lines):
            return tuple(lines)
    except TimeoutError:
        # A timed-out worker saw this request and was retired. Let a fresh
        # empty process load Vision before the next question.
        if standby:
            standby.prime()
    except (OSError, UnicodeError, subprocess.SubprocessError):
        pass
    return None


async def quick_read(session, before, after, *, current, readings=None, follow_id=None):
    """Ephemeral local OCR, independent of the model stream and its timings."""
    from .dispatch import frame_scope

    if readings is None:
        readings = await read_pair(before.jpeg, after.jpeg, standby=session.digit_standby)
    if not readings or len(set(readings)) == 1 or not current():
        return
    latest = session.ring.newest()
    if (not session.local_live or not session.owner or session.guard_tripped() or session.stopping
            or session.frame_hold(before) or session.frame_hold(after) or session.frame_hold(latest)
            or not latest or frame_scope(latest) != frame_scope(after) or latest.jpeg != after.jpeg):
        return
    extra = {"follow_id": follow_id} if follow_id else {}
    await session.emit("live.transcript", role="agent", text=" → ".join(readings), final=False, reading=True, **extra)


if __name__ == "__main__":
    _worker()
