"""Install the offline English reply voice in the Apple silicon app at build time."""

from __future__ import annotations

import hashlib
import os
import shutil
import subprocess
import sys
import tarfile
import zipfile
from pathlib import Path

MODEL = "kokoro-multi-lang-v1_0"
COMPACT_MODEL = "kokoro-int8-multi-lang-v1_0"
COMPACT_ARCHIVE = (
    f"https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/{COMPACT_MODEL}.tar.bz2",
    "72c347230107ef8a31098ec4d468a605244beef5f1ed00db97efa13518800653",
)
WHEELS = [
    ("https://files.pythonhosted.org/packages/8e/f5/43071a8120532a57bceb4f3ccd3cc7fb1bd6e17d9465b56e58f3c9b16876/"
     "sherpa_onnx-1.13.3-cp313-cp313-macosx_11_0_arm64.whl",
     "be57b1599b65dfa3ccc1ee6750c865b23f43556325a853e2e7827aa6be180023"),
    ("https://files.pythonhosted.org/packages/a3/5c/9846e0be70b704fa98918bfcbca904e64ed96b8d0eca5af7d938ef0f1157/"
     "sherpa_onnx_core-1.13.3-py3-none-macosx_11_0_arm64.whl",
     "23efbad8af51c794fbd560622bdec5ece9b459d6d20b0a72de230701f9ec1cad"),
]
ASSETS = [
    (f"https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/{MODEL}.tar.bz2",
     "60703707bc05ccd48d60e1eb723f38b07d6e474795a0b6a588d7220400e0f7a4"),
    ("https://raw.githubusercontent.com/espeak-ng/espeak-ng/1.52.0/COPYING",
     "8ceb4b9ee5adedde47b31e975c1d90c73ad27b6b165a1dcd80c7c545eb65b903"),
    ("https://raw.githubusercontent.com/microsoft/onnxruntime/v1.24.4/LICENSE",
     "2f07c72751aed99790b8a4869cf2311df85a860b22ded05fa22803587a48922c"),
]


def fetch(cache: Path, url: str, expected: str) -> Path:
    path = cache / url.rsplit("/", 1)[-1]
    if not path.exists():
        tmp = path.with_suffix(".part")
        subprocess.run(["curl", "-fsSL", "--proto", "=https", "--proto-redir", "=https",
                        "--retry", "2", "-o", str(tmp), url], check=True)
        tmp.replace(path)
    with path.open("rb") as f:
        if hashlib.file_digest(f, "sha256").hexdigest() != expected:
            path.unlink()
            raise ValueError(f"Voice asset hash mismatch for {path.name}")
    return path


def stage(brain: Path, cache: Path) -> None:
    cache.mkdir(parents=True, exist_ok=True)
    target = brain / "kokoro"
    target.mkdir(exist_ok=True)
    compact = os.environ.get("VOICE_STATION_COMPACT_VOICE") == "1"
    assets = [COMPACT_ARCHIVE, *ASSETS[1:]] if compact else ASSETS
    model = COMPACT_MODEL if compact else MODEL
    weights = "model.int8.onnx" if compact else "model.onnx"
    required = {"tokens.txt", "voices.bin", weights, "LICENSE", "espeak-ng-data"}
    archive, espeak, ort = [fetch(cache, *spec) for spec in assets]
    with tarfile.open(archive, "r|bz2") as tar:
        for member in tar:
            name = Path(member.name)
            if not member.isfile():
                continue
            if name.is_absolute() or ".." in name.parts or name.parts[0] != model:
                raise ValueError("Invalid voice asset path")
            rel = name.relative_to(model)
            if rel.parts[0] != "espeak-ng-data" and str(rel) not in {"tokens.txt", "voices.bin", weights, "LICENSE"}:
                continue
            required.discard(rel.parts[0])
            dest = target / ("model.onnx" if str(rel) == weights else rel)
            dest.parent.mkdir(parents=True, exist_ok=True)
            with tar.extractfile(member) as src, dest.open("wb") as out:
                shutil.copyfileobj(src, out)
    if required:
        raise ValueError(f"Incomplete voice archive: {sorted(required)}")
    for spec in WHEELS:
        with zipfile.ZipFile(fetch(cache, *spec)) as z:
            for name in z.namelist():
                if name.startswith("sherpa_onnx/") or ".dist-info/licenses/" in name:
                    z.extract(name, target)
    shutil.copyfile(espeak, target / "espeak-ng-LICENSE")
    shutil.copyfile(ort, target / "onnxruntime-LICENSE")
    shutil.copyfile(Path(__file__).with_name("voice_worker.py"), target / "voice_worker.py")
    (target / "SOURCES.txt").write_text(
        "Kokoro-82M by hexgrad, https://huggingface.co/hexgrad/Kokoro-82M\n"
        "Sherpa-ONNX https://github.com/k2-fsa/sherpa-onnx/tree/v1.13.3\n"
        "eSpeak NG https://github.com/espeak-ng/espeak-ng/tree/1.52.0\n"
        "ONNX Runtime https://github.com/microsoft/onnxruntime/tree/v1.24.4\n"
        + "".join(url + "  " + digest + "\n" for url, digest in assets + WHEELS)
    )


if __name__ == "__main__":
    stage(Path(sys.argv[1]), Path(sys.argv[2]))
