"""Private on-device TTS subprocess. One JSON request per line, length-prefixed WAV responses."""

import array
import io
import json
import math
import sys
import wave
from pathlib import Path


def synthesize(tts, request):
    text = request["text"]
    rate = request["speed"]
    voice = request["speaker"]
    if not isinstance(text, str) or not text.strip() or len(text) > 400:
        raise ValueError("Invalid text")
    if type(voice) is not int or voice not in (2, 3, 10, 14):
        raise ValueError("Unknown voice")
    if not math.isfinite(rate) or not 0.6 <= rate <= 1.6:
        raise ValueError("Invalid rate")
    audio = tts.generate(text, sid=voice, speed=rate)
    raw = audio.samples
    if audio.sample_rate != 24000 or not 0 < len(raw) <= 24000 * 90:
        raise ValueError("Invalid speech")
    # Keep a consistent listening level without flattening inflection.
    # Limit gain to 6 dB and leave headroom for peaks.
    peak = max(abs(x) for x in raw)
    rms = math.sqrt(sum(x * x for x in raw) / len(raw))
    if not math.isfinite(rms) or rms < 0.0001:
        raise ValueError("Invalid signal")
    gain = min(2.0, 0.89 / peak, 0.126 / rms)
    samples = array.array("h", (round(x * gain * 32767) for x in raw))
    if sys.byteorder != "little":
        samples.byteswap()
    result = io.BytesIO()
    with wave.open(result, "wb") as w:
        w.setparams((1, 2, audio.sample_rate, 0, "NONE", ""))
        w.writeframes(memoryview(samples).cast("B"))
    return result.getvalue()


def main():
    root = Path(__file__).resolve().parent
    sys.path.insert(0, str(root))
    import sherpa_onnx as sh

    kokoro = sh.OfflineTtsKokoroModelConfig(
        model=str(root / "model.onnx"),
        voices=str(root / "voices.bin"),
        tokens=str(root / "tokens.txt"),
        data_dir=str(root / "espeak-ng-data"),
        lang="en-us",
    )
    model = sh.OfflineTtsModelConfig(kokoro=kokoro, num_threads=4, provider="cpu")
    tts = sh.OfflineTts(sh.OfflineTtsConfig(model=model))
    for line in sys.stdin.buffer:
        try:
            wav = synthesize(tts, json.loads(line))
        except Exception:
            wav = b""
        sys.stdout.buffer.write(len(wav).to_bytes(4, "big"))
        sys.stdout.buffer.write(wav)
        sys.stdout.buffer.flush()
        del wav


if __name__ == "__main__":
    main()
