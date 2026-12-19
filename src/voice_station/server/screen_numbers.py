"""Optional, local digit reading for questions about a numerical screen change.

The two JPEGs are already approved for this turn. A short-lived worker reads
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
    for _ in range(2):
        size = int.from_bytes(sys.stdin.buffer.read(4), "big")
        if not 0 < size <= 8_000_000:
            return
        number = _read(sys.stdin.buffer.read(size))
        if number is None:
            return
        print(number)


async def read_pair(before, after):
    """Fail open to ordinary vision reasoning if the local check is unavailable."""
    if sys.platform != "darwin" or getattr(sys, "frozen", False) or not sys.executable:
        return None
    if not all(0 < len(jpeg) <= 8_000_000 for jpeg in (before, after)):
        return None
    data = b"".join(len(jpeg).to_bytes(4, "big") + jpeg for jpeg in (before, after))
    try:
        # Keep the websocket responsive. The worker has no need for the
        # model credentials or other environment of the running service.
        result = await asyncio.to_thread(
            subprocess.run, [sys.executable, "-I", "-B", __file__],
            input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=1.5, check=True, env={},
        )
        lines = result.stdout.decode("ascii").splitlines()
        if len(lines) == 2 and all(single_number([(line, 1)]) for line in lines):
            return tuple(lines)
    except (OSError, UnicodeError, subprocess.SubprocessError):
        pass
    return None


if __name__ == "__main__":
    _worker()
