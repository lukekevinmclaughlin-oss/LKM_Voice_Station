# Third-party notices

Portions of LKM Voice Station are derived from open-source software
distributed under the MIT License, whose terms require the following
notice to be kept with copies of the software:

```
MIT License

Copyright (c) 2026 Freefall contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Offline English speech on Apple silicon

The packaged macOS build includes [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M)
by hexgrad, the [sherpa-onnx voice pack](https://k2-fsa.github.io/sherpa/onnx/tts/all/Chinese-English/kokoro-multi-lang-v1_0.html),
[sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx/tree/v1.13.3),
[ONNX Runtime](https://github.com/microsoft/onnxruntime/tree/v1.24.4) and
[eSpeak NG data](https://github.com/espeak-ng/espeak-ng/tree/1.52.0).
The bundle stores upstream license files and a manifest of download URLs and
checksums under `Contents/Resources/brain/kokoro/`. See `scripts/bundle_voice.py`
for the list of assets included at build time.
