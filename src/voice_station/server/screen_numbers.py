"""Optional, local digit reading for questions about a numerical screen change.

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


def _read(jpeg):
    # The existing macOS runtime bundles PyObjC. Use native collections so
    # a Vision worker thread never needs Python to access the request array.
    import objc
    from Foundation import NSArray, NSData, NSDictionary

    with objc.autorelease_pool():
        request = objc.lookUpClass("VNRecognizeTextRequest").alloc().init()
        request.setRecognitionLevel_(1)  # VNRequestTextRecognitionLevelFast
        request.setUsesLanguageCorrection_(False)
        data = NSData.dataWithBytes_length_(jpeg, len(jpeg))
        handler = objc.lookUpClass("VNImageRequestHandler").alloc().initWithData_options_(data, NSDictionary.dictionary())
        if not handler.performRequests_error_(NSArray.arrayWithObject_(request), objc.NULL):
            return None
        observations = request.results()
        if not observations or len(observations) != 1:
            return None
        return single_number([(str(c.string()), c.confidence()) for c in observations[0].topCandidates_(1)])


def _worker():
    import objc

    objc.loadBundle("Vision", {}, bundle_path="/System/Library/Frameworks/Vision.framework", scan_classes=False)
    for _ in range(3):
        size = int.from_bytes(sys.stdin.buffer.read(4), "big")
        if not 0 < size <= 8_000_000:
            return
        number = _read(sys.stdin.buffer.read(size))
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


async def read_sequence(*pictures, standby=None):
    """Fail open to ordinary vision reasoning if the local check is unavailable."""
    if sys.platform != "darwin" or getattr(sys, "frozen", False) or not sys.executable:
        return None
    if len(pictures) not in (1, 2, 3) or not all(0 < len(jpeg) <= 8_000_000 for jpeg in pictures):
        return None
    # Join headers and buffers once. Concatenating each pair first kept two
    # copies of every image alive during a multiple-screen comparison.
    data = b"".join(part for jpeg in pictures for part in (len(jpeg).to_bytes(4, "big"), jpeg))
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
