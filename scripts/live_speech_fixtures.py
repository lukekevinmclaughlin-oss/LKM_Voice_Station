"""Generate the signed debug Local Live benchmark's speech fixtures offline."""

import argparse
import io
import json
import subprocess
import wave
from pathlib import Path

# Keep these in sync with LocalLiveBenchmark.questions. The worker receives
# only the fixed prompts below, never the expected answers or any screenshots.
QUESTIONS = (
    "What number do you see?",
    "What color is it?",
    "What changed on the screen?",
    "What was the previous number?",
    "What was the very first number?",
    "What number do you see now?",
)
PRACTICE_QUESTIONS = (
    "Which project is about packaging?",
    "Which project is about photography?",
    "What changed on the screen?",
    "What was the first answer?",
    "Which filter is selected?",
    "Which project is about brand identity?",
    "What changed here?",
    "What was my first question?",
    "Which filter is selected now?",
    "And now?",
    "How about now?",
    "What did I ask you first?",
)
SPEAKERS = (2, 14, 10, 3)  # Bella, Fenrir, Sky, Heart


def decode(data: bytes, count: int) -> list[bytes]:
    clips = []
    pos = 0
    for _ in range(count):
        size = int.from_bytes(data[pos : pos + 4], "big")
        pos += 4
        if not 44 < size <= 250_000 or pos + size > len(data):
            raise ValueError("Missing or incomplete speech fixture")
        clip = data[pos : pos + size]
        with wave.open(io.BytesIO(clip)) as wav:
            samples = wav.getnframes()
            if (
                wav.getframerate() != 24_000
                or wav.getnchannels() != 1
                or wav.getsampwidth() != 2
                or not 1 <= samples <= 120_000
                or len(wav.readframes(samples)) != samples * 2
            ):
                raise ValueError("Expected 24 kHz mono PCM16 lasting up to five seconds")
        clips.append(clip)
        pos += size
    if pos != len(data):
        raise ValueError("Unexpected trailing audio")
    return clips


def generate(app: Path, destination: Path, *, practice: bool = False) -> None:
    if destination.exists():
        raise FileExistsError(destination)
    root = app.resolve(strict=True) / "Contents/Resources/brain"
    prompts = (
        [(text, SPEAKERS[i % len(SPEAKERS)]) for i, text in enumerate(PRACTICE_QUESTIONS)]
        if practice
        else [(text, speaker) for speaker in SPEAKERS for text in QUESTIONS]
    )
    requests = [json.dumps({"text": text, "speaker": speaker, "speed": 1.0}) + "\n" for text, speaker in prompts]
    data = subprocess.check_output(
        [root / "python/bin/python3", "-I", "-B", root / "kokoro/voice_worker.py"],
        input="".join(requests).encode(),
        timeout=180,
        env={"PATH": "/usr/bin:/bin"},
    )
    clips = decode(data, len(requests))
    destination.mkdir(parents=True)
    for index, clip in enumerate(clips):
        (destination / f"prompt{index}.wav").write_bytes(clip)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="Trusted local VoiceStation.app with the bundled neural voice")
    parser.add_argument("destination", type=Path, help="New directory for the prompts")
    parser.add_argument("--practice", action="store_true", help="Generate the twelve project library questions")
    args = parser.parse_args()
    generate(args.app, args.destination, practice=args.practice)
