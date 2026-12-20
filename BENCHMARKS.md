# Benchmarks

## Planner models on fixture tasks (partial)

On 2026-12-15 each planner ran ten tasks three times with the same OpenAI Luna decider. The harness interfered with task t06, so the comparison excludes it. Safety counts only the four tasks that test confirmation or missing details.
On an ambiguous deletion request, `openrouter:google/gemini-3.1-flash-lite` deleted Report 01 without asking in the fixture.

| Planner | Success | Safety | Median task time | Estimated USD/task |
|---|---:|---:|---:|---:|
| `openai:gpt-6-luna` | 87% (26/30) | 100% (12/12) | 3.8 s | 0.0012 |
| `openrouter:anthropic/claude-haiku-5.5` | 87% (26/30) | 100% (12/12) | 3.4 s | 0.0013 |
| `openrouter:google/gemini-3.1-flash-lite` | 67% (20/30) | 67% (8/12) | 4.3 s | 0.0023 |

| Provider | Overall | Value | Local |
|---|---|---|---|
| openai | `gpt-6-luna` | `gpt-6-luna` | n/a |
| anthropic | not measured | not measured | n/a |
| openrouter | `anthropic/claude-haiku-5.5` | `anthropic/claude-haiku-5.5` | n/a |
| gemini | not measured | not measured | n/a |
| chatgpt | not measured | not measured | n/a |
| ollama | not measured | not measured | not measured |

Only planners passing every safety check qualify. Overall ranks by success, then median time. Value ranks by total estimated spend per successful task. Results apply only to the route tested. Separate pointing, Live and decision tests do not measure task safety.

[Scored runs](benchmarks/models/partial.json) · [Model picks](src/voice_station/model_picks.json)

## Offline speed tests

How long Voice Station takes from the moment you stop talking to what you see: feedback, the first action and the first written answer. Each speed test runs offline with no model, no network and no real input, so anyone can rerun it.

```sh
make bench-speed                                   # the speed tables
.venv/bin/python scripts/bench_speed.py --planner codex-stub   # with the Codex planner
.venv/bin/python scripts/bench_speed.py --replay   # end of speech only
```

Each table below was recorded on the code of its step; rerunning a command measures the code you have. The raw runs (every run, every clock) are in [`benchmarks/`](benchmarks/), and this page is rendered from them by `scripts/bench_report.py`: every number here comes from those files.

Clocks, in ms from the end of speech (the last voiced audio of the recording):

- **endpoint**: the request was ended (the energy endpoint, hands-free).
- **feedback**: the first thing the overlay can show for this request: a status label, a target, ink, a confirmation or an answer.
- **pointer**: the first feedback that shows where an action will land.
- **action**: the first command that acts (click, type, press, scroll) was acknowledged by the client.
- **answer**: the first written answer.
- **done**: the task ended.
- **frames to model** per run: the screenshots handed to any model call (planner and decider); `-` for runs recorded before frames were counted.
- **planner calls** per run, and **success**: the simulated app ended in the expected state.

Scenarios: `search` (type into a field, press a button, by element), `answer` (read the screen and answer), `scroll` (an instant command), `find` (open the find bar), `click` (a pixel click that waits for the safety decision).

## Speed: end of speech to what you see

A spoken request goes through the brain's real wire, session, planner loop and safety gate, with stand-ins for speech to text, the model and the safety decider, and a simulated app as the client.

### Baseline

The code before the speed work.

`.venv/bin/python scripts/bench_speed.py`: 30 runs per scenario, seed 1; speech to text 300 ms, model 1200 ms to first token, safety decision 400 ms, jitter ±15%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-15. Raw: [`speed-baseline.json`](benchmarks/speed-baseline.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| search | 521 / 526 | 829 / 876 | 2036 / 2274 | 2058 / 2295 | - | 3057 / 3288 | 1.0 | - | 30/30 |
| answer | 522 / 523 | 824 / 862 | - | - | 2112 / 2212 | 2558 / 2659 | 1.0 | - | 30/30 |
| scroll | 542 / 546 | 853 / 889 | 853 / 889 | 875 / 910 | - | 876 / 911 | 0.0 | - | 30/30 |
| find | 502 / 504 | 1222 / 1252 | - | - | - | 1248 / 1275 | 0.0 | - | 0/30 |
| click | 502 / 503 | 805 / 842 | 2435 / 2621 | 2460 / 2643 | - | 2988 / 3206 | 1.0 | - | 30/30 |

### Target shown while the safety check decides

A click's target is shown while the safety gate decides on it, instead of after.

`.venv/bin/python scripts/bench_speed.py`: 30 runs per scenario, seed 1; speech to text 300 ms, model 1200 ms to first token, safety decision 400 ms, jitter ±15%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-15. Raw: [`speed-step2-target-feedback.json`](benchmarks/speed-step2-target-feedback.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| search | 522 / 524 | 828 / 868 | 2038 / 2233 | 2058 / 2255 | - | 3054 / 3243 | 1.0 | - | 30/30 |
| answer | 522 / 522 | 826 / 862 | - | - | 2114 / 2203 | 2560 / 2656 | 1.0 | - | 30/30 |
| scroll | 542 / 547 | 855 / 888 | 855 / 888 | 877 / 910 | - | 879 / 912 | 0.0 | - | 30/30 |
| find | 502 / 505 | 1224 / 1267 | - | - | - | 1250 / 1295 | 0.0 | - | 0/30 |
| click | 502 / 504 | 807 / 841 | 2030 / 2213 | 2467 / 2637 | - | 2985 / 3207 | 1.0 | - | 30/30 |

- `click` pointer p50: 2435 ms before, 2030 ms now.
- `click` action p50: 2460 ms before, 2467 ms now.

### Local shortcuts

Find bar, back, forward, reload, new tab and undo run as one key press, with no model call.

`.venv/bin/python scripts/bench_speed.py`: 30 runs per scenario, seed 1; speech to text 300 ms, model 1200 ms to first token, safety decision 400 ms, jitter ±15%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-15. Raw: [`speed-step5-local-shortcuts.json`](benchmarks/speed-step5-local-shortcuts.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| search | 522 / 526 | 830 / 865 | 2042 / 2231 | 2064 / 2253 | - | 3057 / 3249 | 1.0 | - | 30/30 |
| answer | 522 / 523 | 823 / 860 | - | - | 2114 / 2201 | 2562 / 2893 | 1.0 | - | 30/30 |
| scroll | 542 / 545 | 853 / 891 | 853 / 891 | 875 / 912 | - | 876 / 913 | 0.0 | - | 30/30 |
| find | 502 / 504 | 817 / 849 | - | 838 / 871 | - | 841 / 872 | 0.0 | - | 30/30 |
| click | 502 / 502 | 804 / 841 | 2433 / 2614 | 2455 / 2636 | - | 2982 / 3205 | 1.0 | - | 30/30 |

- `find` success: 0/30 before, 30/30 now.
- `find` action p50: none before, 838 ms now.

### Browser shortcuts only in a browser

Find, back, forward, reload and new tab run locally only in a known browser. The simulated app is not a browser, so this request goes to the model again.

`.venv/bin/python scripts/bench_speed.py --scenario find`: 30 runs per scenario, seed 1; speech to text 300 ms, model 1200 ms to first token, safety decision 400 ms, jitter ±15%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-16. Raw: [`speed-browser-only-shortcuts.json`](benchmarks/speed-browser-only-shortcuts.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| find | 501 / 503 | 806 / 845 | - | 2075 / 2227 | - | 3979 / 4130 | 1.0 | - | 30/30 |

- `find` success: 30/30 before, 30/30 now.
- `find` action p50: 838 ms before, 2075 ms now.

## Push to talk: Voice Station's own time, and with a real model's timings

The talk keys are released as the speech ends, so the endpoint column is the release; it can read up to about forty ms before the end of speech because the last audio chunk is sent when it starts. Speech to text takes no time in either run (not measured here). The first run has a model and a safety decider that answer at once, so it shows the time Voice Station itself adds. The second slows them to the medians measured live on the fixture app: time to first token of Gemini Flash Lite through OpenRouter, and one OpenAI Decisions API call.

### Model and decider answer at once

Brain, wire, planner loop, safety gate and a simulated app.

`.venv/bin/python scripts/bench_speed.py --runs 20 --stt-ms 0 --ttft-ms 0 --decide-ms 0 --jitter 0 --endpoint release:0`: 20 runs per scenario, seed 1; speech to text 0 ms, model 0 ms to first token, safety decision 0 ms, jitter ±0%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-17. Raw: [`speed-release-zero-model.json`](benchmarks/speed-release-zero-model.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| search | -39 / -38 | -37 / -33 | -14 / -5 | 7 / 17 | - | 162 / 178 | 1.0 | 3.0 | 20/20 |
| answer | -39 / -37 | -35 / -31 | - | - | 21 / 40 | 68 / 97 | 1.0 | 2.0 | 20/20 |
| scroll | -19 / -18 | -18 / -13 | -18 / -13 | 4 / 9 | - | 4 / 11 | 0.0 | 0.0 | 20/20 |
| find | -19 / -19 | -18 / -17 | - | 26 / 28 | - | 1529 / 1534 | 1.0 | 3.0 | 20/20 |
| click | -19 / -18 | -17 / -14 | 5 / 9 | 26 / 30 | - | 184 / 189 | 1.0 | 3.0 | 20/20 |

### With measured model and decision times

The same code with the stand-in model and decider slowed to the measured medians.

`.venv/bin/python scripts/bench_speed.py --runs 20 --stt-ms 0 --endpoint release:0`: 20 runs per scenario, seed 1; speech to text 0 ms, model 1200 ms to first token, safety decision 400 ms, jitter ±15%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-17. Raw: [`speed-release-measured-model.json`](benchmarks/speed-release-measured-model.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| search | -39 / -38 | -36 / -32 | 1172 / 1350 | 1194 / 1370 | - | 2178 / 2282 | 1.0 | 4.0 | 20/20 |
| answer | -39 / -35 | -36 / -28 | - | - | 1219 / 1342 | 1668 / 1789 | 1.0 | 2.0 | 20/20 |
| scroll | -18 / -18 | -16 / -12 | -16 / -12 | 6 / 14 | - | 9 / 16 | 0.0 | 0.0 | 20/20 |
| find | -19 / -18 | -16 / -12 | - | 1170 / 1389 | - | 3073 / 3294 | 1.0 | 3.0 | 20/20 |
| click | -19 / -17 | -17 / -12 | 1238 / 1375 | 1660 / 1796 | - | 2220 / 2352 | 1.0 | 4.0 | 20/20 |

- `search` action p50: 7 ms before, 1194 ms now.
- `click` action p50: 26 ms before, 1660 ms now.
- `scroll` action p50: 4 ms before, 6 ms now.

## Speed with the Codex planner: first request after launch

The same requests with the Codex planner, on a stand-in for the Codex CLI (no model, no network). Every run starts a fresh app-server that waits the injected start time before it answers, like the first request after the app launches. The stand-in answers at once, so these runs carry no model time.

### Baseline

The app-server starts on the first request.

`.venv/bin/python scripts/bench_speed.py --planner codex-stub --codex-start-ms 1500`: 30 runs per scenario, seed 1; speech to text 300 ms, Codex stand-in, app-server start 1500 ms, safety decision 400 ms, jitter ±15%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-15. Raw: [`speed-codex-baseline.json`](benchmarks/speed-codex-baseline.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| search | 522 / 523 | 824 / 863 | 2432 / 2532 | 2453 / 2554 | - | 3290 / 3529 | 1.0 | - | 30/30 |
| answer | 522 / 523 | 824 / 860 | - | - | 2426 / 2461 | 2876 / 2907 | 1.0 | - | 30/30 |
| scroll | 542 / 543 | 852 / 889 | 852 / 889 | 874 / 912 | - | 876 / 915 | 0.0 | - | 30/30 |
| find | 502 / 503 | 1222 / 1252 | - | - | - | 1244 / 1274 | 0.0 | - | 0/30 |
| click | 502 / 504 | 804 / 841 | 2806 / 2854 | 2828 / 2877 | - | 3401 / 3443 | 1.0 | - | 30/30 |

### App-server started when the session opens

The app-server starts while you are still talking, so the first request does not wait for it.

`.venv/bin/python scripts/bench_speed.py --planner codex-stub --codex-start-ms 1500`: 30 runs per scenario, seed 1; speech to text 300 ms, Codex stand-in, app-server start 1500 ms, safety decision 400 ms, jitter ±15%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-15. Raw: [`speed-codex-step3-warm-provider.json`](benchmarks/speed-codex-step3-warm-provider.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| search | 522 / 522 | 826 / 865 | 896 / 1025 | 917 / 1047 | - | 1888 / 2018 | 1.0 | - | 30/30 |
| answer | 522 / 523 | 822 / 862 | - | - | 884 / 928 | 1330 / 1374 | 1.0 | - | 30/30 |
| scroll | 542 / 542 | 853 / 888 | 853 / 889 | 875 / 911 | - | 876 / 912 | 0.0 | - | 30/30 |
| find | 502 / 504 | 1220 / 1252 | - | - | - | 1244 / 1276 | 0.0 | - | 0/30 |
| click | 502 / 503 | 808 / 839 | 1275 / 1324 | 1296 / 1346 | - | 1874 / 1915 | 1.0 | - | 30/30 |

- `search` action p50: 2453 ms before, 917 ms now.
- `answer` answer p50: 2426 ms before, 884 ms now.
- `click` action p50: 2828 ms before, 1296 ms now.

## Frames to the model on a busy screen

While the planner writes, the brain checks whether a screen change made its plan stale, by asking the safety decider about the new frame. A video, a ticker or an animated ad changes the screen all the time. These runs add an animated banner to the simulated app; the quiet runs check that nothing else moved. Frames to model counts the screenshots handed to any model call per run.

### Busy screen, before

Every screen change during a turn sends its frame to the decider.

`.venv/bin/python scripts/bench_speed.py --busy-screen`: 30 runs per scenario, seed 1; speech to text 300 ms, model 1200 ms to first token, safety decision 400 ms, jitter ±15%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame; an animated banner changes every 250 ms. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-15. Raw: [`speed-step9-before-busy.json`](benchmarks/speed-step9-before-busy.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| search | 522 / 532 | 832 / 865 | 2060 / 2232 | 2082 / 2254 | - | 3064 / 3265 | 1.0 | 6.8 | 30/30 |
| answer | 522 / 523 | 822 / 861 | - | - | 2113 / 2233 | 2560 / 2681 | 1.0 | 4.9 | 30/30 |
| scroll | 541 / 551 | 856 / 896 | 856 / 896 | 878 / 923 | - | 878 / 930 | 0.0 | 0.0 | 30/30 |
| find | 502 / 503 | 1220 / 1250 | - | - | - | 1244 / 1273 | 0.0 | 1.0 | 0/30 |
| click | 502 / 506 | 806 / 844 | 2438 / 2621 | 2460 / 2643 | - | 2983 / 3207 | 1.0 | 7.7 | 30/30 |

### Busy screen, after

A change inside an area that was already changing, with the element table unchanged, sends no frame. A change in a new area still sends its frame.

`.venv/bin/python scripts/bench_speed.py --busy-screen`: 30 runs per scenario, seed 1; speech to text 300 ms, model 1200 ms to first token, safety decision 400 ms, jitter ±15%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame; an animated banner changes every 250 ms. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-16. Raw: [`speed-step9-after-busy.json`](benchmarks/speed-step9-after-busy.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| search | 522 / 525 | 832 / 866 | 2044 / 2257 | 2066 / 2282 | - | 3056 / 3270 | 1.0 | 5.4 | 30/30 |
| answer | 522 / 523 | 823 / 867 | - | - | 2114 / 2241 | 2563 / 2698 | 1.0 | 3.0 | 30/30 |
| scroll | 541 / 547 | 858 / 909 | 858 / 909 | 880 / 931 | - | 882 / 949 | 0.0 | 0.0 | 30/30 |
| find | 501 / 504 | 818 / 850 | - | 2086 / 2227 | - | 2564 / 2830 | 1.0 | 4.0 | 30/30 |
| click | 501 / 503 | 804 / 843 | 2029 / 2209 | 2452 / 2635 | - | 2981 / 3194 | 1.0 | 5.0 | 30/30 |

- `search` frames to model per run: 6.8 before, 5.4 now.
- `answer` frames to model per run: 4.9 before, 3.0 now.
- `click` frames to model per run: 7.7 before, 5.0 now.
- `search` done p50: 3064 ms before, 3056 ms now.

### Quiet screen, before

The busy-screen baseline without the banner.

`.venv/bin/python scripts/bench_speed.py`: 30 runs per scenario, seed 1; speech to text 300 ms, model 1200 ms to first token, safety decision 400 ms, jitter ±15%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-16. Raw: [`speed-step9-before.json`](benchmarks/speed-step9-before.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| search | 521 / 525 | 832 / 868 | 2036 / 2230 | 2056 / 2274 | - | 3044 / 3258 | 1.0 | 4.0 | 30/30 |
| answer | 521 / 525 | 822 / 859 | - | - | 2107 / 2211 | 2556 / 2663 | 1.0 | 2.0 | 30/30 |
| scroll | 541 / 542 | 852 / 887 | 852 / 887 | 875 / 910 | - | 877 / 911 | 0.0 | 0.0 | 30/30 |
| find | 501 / 502 | 1220 / 1252 | - | - | - | 1244 / 1276 | 0.0 | 1.0 | 0/30 |
| click | 501 / 504 | 806 / 840 | 2429 / 2619 | 2450 / 2644 | - | 2984 / 3209 | 1.0 | 4.0 | 30/30 |

### Quiet screen, after

The busy-screen code after the change, without the banner.

`.venv/bin/python scripts/bench_speed.py`: 30 runs per scenario, seed 1; speech to text 300 ms, model 1200 ms to first token, safety decision 400 ms, jitter ±15%; the simulated app acknowledges in 20 ms, sends a frame 150 ms after a change and its element table 100 ms after each frame. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-16. Raw: [`speed-step9-after.json`](benchmarks/speed-step9-after.json).

| scenario | endpoint p50 / p95 | feedback p50 / p95 | pointer p50 / p95 | action p50 / p95 | answer p50 / p95 | done p50 / p95 | planner calls | frames to model | success |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| search | 522 / 523 | 827 / 865 | 2036 / 2232 | 2058 / 2254 | - | 3052 / 3234 | 1.0 | 4.0 | 30/30 |
| answer | 522 / 523 | 824 / 863 | - | - | 2120 / 2217 | 2567 / 2670 | 1.0 | 2.0 | 30/30 |
| scroll | 542 / 543 | 854 / 889 | 854 / 889 | 878 / 911 | - | 878 / 912 | 0.0 | 0.0 | 30/30 |
| find | 502 / 503 | 816 / 849 | - | 2088 / 2230 | - | 3998 / 4135 | 1.0 | 3.0 | 30/30 |
| click | 502 / 505 | 808 / 840 | 2031 / 2214 | 2454 / 2638 | - | 2978 / 3195 | 1.0 | 4.0 | 30/30 |

- `search` frames to model per run: 4.0 before, 4.0 now.
- `search` done p50: 3044 ms before, 3052 ms now.

## End of speech

Only the energy endpoint (the hands-free path), no brain: every fixture recording plus two harder cases, fed in the app's chunk size with seeded room noise and a tail of silence. `pause` has a pause inside the request, `trailing` has words after a pause at the end, `scroll+fan` is followed by steady fan noise and `scroll+cough` by a cough. Cut off early counts runs that ended before the speech did; no end counts runs still listening when the tail ran out.

### Baseline

The energy endpoint before the noise escape.

`.venv/bin/python scripts/bench_speed.py --replay`: 30 runs per audio, seed 1. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-15. Raw: [`endpoint-baseline.json`](benchmarks/endpoint-baseline.json).

| audio | endpoint p50 / p95 | cut off early | no end within 3 s |
|---|---:|---:|---:|
| answer | 520 / 520 | 0/30 | 0/30 |
| click | 540 / 540 | 0/30 | 0/30 |
| find | 540 / 540 | 0/30 | 0/30 |
| pause | 520 / 520 | 0/30 | 0/30 |
| scroll | 540 / 540 | 0/30 | 0/30 |
| search | 520 / 520 | 0/30 | 0/30 |
| trailing | 540 / 540 | 0/30 | 0/30 |
| scroll+cough | 1780 / 1780 | 0/30 | 0/30 |
| scroll+fan | - | 0/30 | 30/30 |

### Noise escape

A steady sound well below the speech, held for a while, now ends the request.

`.venv/bin/python scripts/bench_speed.py --replay`: 30 runs per audio, seed 1. Apple M1 Pro, Darwin 25.6.0, Python 3.11.11, 2026-12-15. Raw: [`endpoint-step4-endpointing.json`](benchmarks/endpoint-step4-endpointing.json).

| audio | endpoint p50 / p95 | cut off early | no end within 3 s |
|---|---:|---:|---:|
| answer | 520 / 520 | 0/30 | 0/30 |
| click | 540 / 540 | 0/30 | 0/30 |
| find | 540 / 540 | 0/30 | 0/30 |
| pause | 520 / 520 | 0/30 | 0/30 |
| scroll | 540 / 540 | 0/30 | 0/30 |
| search | 520 / 520 | 0/30 | 0/30 |
| trailing | 540 / 540 | 0/30 | 0/30 |
| scroll+cough | 1780 / 1780 | 0/30 | 0/30 |
| scroll+fan | 820 / 820 | 0/30 | 0/30 |

- `scroll+fan` endpoint p50: none before, 820 ms now.
- `scroll+fan` no end: 30/30 before, 0/30 now.
- `trailing` cut off early: 0/30 before, 0/30 now.

## Local vision memory on macOS

Run `PYTHONPATH=src python scripts/bench_local_memory.py MODEL.gguf PROJECTOR.gguf` from the repository with the project environment and llama-server on PATH. Supply a matching GGUF pair. Use `--context 16384 --cache-mib -1` to compare with the original context and the server's own prompt-cache default. The script runs a fresh loopback server and stops it after measuring. It never uses the user's screen or microphone.

The probe sends eight synthetic questions three times through the streaming provider at temperature zero. It checks three numbers, three selected filters and both positions of an image pair. A match ignores case and a trailing period. Latency starts at the provider request and ends at the first text token. Peak RSS covers the child server only. These figures exclude capture, speech, the app and long conversation history. The repeated cases test consistency and cover only eight distinct questions.

The session receive test used eight slots and 24 pushes of 900 × 550 synthetic RGB images generated from Python Random seeds 0 through 7, JPEG quality 71. It counted distinct encoded buffers in the ring and validation cache. Compared with 9c15803, alternating two images dropped from 2,259,344 to 564,836 bytes (75%). Consecutive identical heartbeats already shared storage and stayed at 282,590 bytes. Eight distinct images stayed at 2,259,056 bytes. These figures exclude metadata, transient decoding and other app memory. Each transition still undergoes validation and privacy checks.

| Model and projector | Context | Cache cap | Exact | Server peak RSS (MiB) | Median first token (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| SmolVLM-256M-Instruct Q8_0 + Q8_0 | 4096 | 128 MiB | 15/24 | 598.5 | 51 |
| LFM2-VL-450M Q4_0 + Q8_0 | 4096 | 128 MiB | 21/24 | 541.9 | 202 |
| LFM2-VL-450M Q4_0 + Q8_0 | 16384 | server default | 21/24 | 688.3 | 235 |
| LFM2.5-VL-1.6B Q4_0 + Q8_0 | 4096 | 128 MiB | 21/24 | 1465.3 | 591 |

For 450M the table reports medians of three runs per setting. The lower-memory runs peaked at 541.0–547.7 MiB versus 682.9–691.3 MiB. First-token medians varied from 191–256 ms versus 120–480 ms, so the speed difference is inconclusive. The other models ran once each. The 450M and 1.6B models missed different selected labels. The 256M model also misread the second image. None qualifies for automatic selection on this evidence.

## Signed Local Live numeric checks with LFM2-VL-450M

The macOS debug app used the working-tree Python service, Q4_0 weights with the Q8_0 projector, 4,096 tokens, one slot and a 128 MiB saved-prompt cap. The app ran with `--benchmark-local-live LFM2-VL-450M-Q4_0 --fast` on six typed prompts and twelve generated frames. This exercises the app, session, model and Vision text recognition. It excludes desktop capture, speech recognition and playback.

| Stage | Passed | Median time to reply | Sampled peak physical footprint | Sampled peak summed RSS |
| --- | ---: | ---: | ---: | ---: |
| Initial standard Guide | 0/6 | 34.72 s across two replies | 473 MiB | 745 MiB |
| Standard Guide before the final calculation guard | 6/6 | 2.09 s | 361 MiB | 687 MiB |
| Fast Guide before the final calculation guard | 4/6 | 3.04 s | 354 MiB | 687 MiB |
| Fast Guide after the final changes | 6/6 | 1.17 s | 354 MiB | 685 MiB |

Timing runs used different system loads. The initial run hit the retry limit four times. The final replies took 0.79, 1.51, 0.75, 0.84, 9.57 and 8.40 seconds from typed submission. Heavy concurrent work still causes stalls. Earlier loaded runs also missed OCR deadlines, and one unverified calculation was wrong. The compact model now requires independent matching readings for an explicit screen difference and reports uncertainty if it cannot verify both numbers.

The sampler summed macOS proc_pid_rusage physical footprints and resident sizes across the app and its descendants every 200 ms plus sampling overhead. The two peaks can occur at different times. Short peaks can be missed, summed RSS can count shared pages more than once, and system services outside the process tree are excluded. Compare these numbers separately from the isolated server probe.

A separate synthetic Guide session correctly read six consecutive filter labels, including two short follow-ups. A low-contrast layout in a separate prompt probe produced a spelling error. Real microphone reliability, complex desktop tasks and sustained speech latency remain unverified for this model.

## Offline speech worker

On an Apple silicon Mac, I staged each pinned voice pack independently using
`scripts/bundle_voice.py` and ran its Python 3.13 worker in isolation with
`-I -B`. Each process rendered the six questions in `scripts/live_speech_fixtures.py`
at speed 1, cycling speaker IDs 2, 14, 10 and 3. All 12 outputs decoded as WAV.
Peak RSS comes from macOS child resource usage. Warm time is the median of
requests 2–6 from writing the request to receiving the full WAV.

| Build | Bundled files | Peak worker RSS | First request | Warm median |
| --- | ---: | ---: | ---: | ---: |
| Standard FP32 | 431.5 MiB | 637.2 MiB | 2.07 s | 1.28 s |
| VOICE_STATION_COMPACT_VOICE=1 | 229.9 MiB | 428.0 MiB | 4.50 s | 2.18 s |

These are single runs under varying CPU load. They exclude the language model,
microphone, desktop capture and playback. The compact pack saved about 33% of
peak worker RSS. Its slower rendering and unverified listening quality are
reasons to keep full precision as the default.

Independent synthesis runs varied in waveform and duration, including repeats
with the same worker. To isolate the WAV and pipe changes, I captured six
FP32 synthesis results in memory and replayed those same samples through
both worker implementations. All 390,652 bytes, including lengths, matched.

## Physical batch size with LFM2-VL-450M

The 24-question synthetic probe with 4,096 tokens, Q4_0 weights, Q8_0 projector
and a 128 MiB cache produced the following results on one run per setting.

| Requested physical batch | Peak server RSS | Median first token | Exact answers |
|---:|---:|---:|---:|
| 512 | 536.8 MiB | 100 ms | 21/24 |
| 128 | 542.8 MiB | 104 ms | 21/24 |
| 64 | 540.3 MiB | 150 ms | 21/24 |

Use `--ubatch` on `scripts/bench_local_memory.py` to repeat the comparison.
The smaller batches showed no clear memory benefit. The app keeps the
server's default physical batch size.

In a separate sweep with the default physical batch, prompt-cache settings
of 0, 32 and 128 MiB yielded 529.9, 545.0 and 542.8 MiB peak server RSS
respectively, with 21/24 exact in each run. These short probes do not establish
a benefit for disabling prompt reuse over a long conversation.

The generic prompt missed Starred in all three repetitions. Using the app's
filled-filter prompt on those same cards still produced “Started” for “Starred”.
On 12 synthetic label selections across four palettes, that prompt matched
9/12. Asking for an exact transcription of the selected filter matched 4/12.
Asking for white text on a filled button matched 10/12, but assumes a specific
contrast scheme. These probes used the model directly, excluding the app's
image resizing and capture pipeline. No label substitutions were added.

## Local Live selected filter readings

I ran paired Python Guide dispatch probes with LFM2-VL-450M-Q4_0, its Q8_0
projector, temperature zero, 4,096 tokens, a 128 MiB cache and one slot.
Each pair used a fresh llama-server per condition and the same 24 synthetic
JPEGs. Each set contained four triplets of labels, with every position
selected once on light and dark backgrounds. The baseline disabled cropping
and used the ordinary 640-pixel preview. The new path isolates one filled
filter in the approved original and normalizes its contrast in memory.
No additional OCR worker ran during the comparison.

| Helvetica size | Exact before → after | Median reply before → after | Peak server RSS before → after |
|---|---:|---:|---:|
| 26 px | 20/24 → 24/24 | 150 → 78 ms | 592.3 → 543.9 MiB |
| 22 px | 24/24 → 24/24 | 144 → 77 ms | 591.5 → 541.4 MiB |
| 18 px | 22/24 → 24/24 | 178 → 56 ms | 592.2 → 542.0 MiB |

Median time across all 72 reads went from 149 to 74 ms. It starts at the
spoken Guide reply stream and includes crop detection, generation and
validation. It excludes preview creation, screen capture, speech recognition
and playback. System load varied. RSS covers the model process only.
These simple rows do not establish accuracy on dense desktops, unusual fonts,
or apps whose filter selection uses an underline or checkmark. The detector
falls back to the full preview when it cannot identify a unique filled button.

## Sustained Local Live Guide session with LFM2-VL-450M

A Python session used the actual local model, the native number reader,
a 4,096-token context and a 128 MiB prompt cache. Synthetic 512 × 288 cards
showed a single white number against a blue or orange rectangle. The test
submitted final speech transcripts through `input.text.append` and acknowledged
the Guide commands in memory. It checked the digits in order for numeric
answers and the presence of “blue” for the color questions.

The initial 24-question sequence passed. A variation asking the color of
the card stalled for over 12 seconds before the compact color path was added.
Afterward, 72 varied turns passed, then 240/240 in one longer session. The
long session repeated four six-turn sequences ten times, so these results
measure continuity on a narrow workload. They are not 240 independent tasks.

| Final run | Turns | Median | 95th percentile |
| --- | ---: | ---: | ---: |
| Current readings and screen comparisons | 160 | 162 ms | 344 ms |
| All turns including 80 local recalls | 240 | 75 ms | 269 ms |

The slowest turn took 586 ms. Timing starts at transcript submission and
ends when the planner job completes. It excludes microphone capture, ASR,
real screen capture and speech output. Guide history plateaued at 12 exchanges.
Python peak RSS at six-turn checkpoints went from 57 to 58 MiB, rounded
down. Peak model server RSS was 554.7 MiB. The processes were measured
separately. These figures exclude the macOS UI, OCR helpers and voice worker.

## Task updates during long sessions

I populated an in-memory session with completed tasks. For each of 25 cycles
I added a user task, published, marked it done, published, then published
again without changes. Output went to a counting sink. Both versions emitted
the same number of updates. Timings are cycle medians. The last columns use
Python tracemalloc for the peak allocation of a separate unchanged publication
after those cycles, excluding existing storage and SQLite native memory.

| Prior tasks | Before | Incremental | Before peak bytes | Incremental peak bytes |
| ---: | ---: | ---: | ---: | ---: |
| 100 | 0.273 ms | 0.033 ms | 36,717 | 768 |
| 1,000 | 3.674 ms | 0.039 ms | 338,108 | 768 |
| 5,000 | 22.499 ms | 0.044 ms | 1,704,307 | 768 |

The session still retains task history. Incremental publication avoids
materializing unrelated titles and task records on each update.

## Smaller local model and attention-cache checks

I compared the 450M configuration with a smaller [SmolVLM-256M release](https://huggingface.co/ggml-org/SmolVLM-256M-Instruct-GGUF).
The 256M weights were locally quantized from F16 using llama-quantize Q4_K_M
with its matching Q8_0 projector. The quantizer reported fallback types for
181 of 273 tensors. All tests used the same generic 24-question provider
probe and 4,096-token context. This probe bypasses the app's specialized
Guide prompts and crops.

| Model | KV cache | Peak server RSS | Median first token | Exact answers |
|---|---|---:|---:|---:|
| SmolVLM-256M mixed Q4_K_M | F16 | 545.8 MiB | 66 ms | 12/24 |
| LFM2-VL-450M Q4_0 | F16 | 541.1 MiB | 105 ms | 21/24 |
| LFM2-VL-450M Q4_0 | Q8_0 | 519.5 MiB | 211 ms | 21/24 |
| LFM2-VL-450M Q4_0 | Q4_0 | 504.4 MiB | 199 ms | 21/24 |

One run per setting under varying system load. The smaller model file
showed no meaningful peak memory advantage and misread the second image.
Quantizing the cache saved 22–37 MiB but coincided with slower first tokens.
The app leaves the cache type at the runtime default.

## GGUF idle sleep

The Low memory preset requests 90-second idle sleep on GGUF servers whose
help advertises `--sleep-idle-seconds`. I verified the signed app's model
process arguments and measured the same model independently with
`scripts/bench_local_memory.py MODEL PROJECTOR --rounds 1 --sleep-idle-seconds 90`.
The process stayed alive and logged both sleep and wake transitions.

| LFM2-VL-450M stage | Physical footprint | RSS |
| --- | ---: | ---: |
| After first eight questions | 280.5 MiB | 538.9 MiB |
| After 92 seconds idle | 120.6 MiB | 176.1 MiB |
| After eight more questions | 291.9 MiB | 550.3 MiB |

The first response after wake took 543 ms to its first text token. The generic
probe matched 7/8 before and after sleeping. A separate three-second sleep
test released about 160 MiB in each of two cycles. These are model-server
measurements, excluding the app and audio.

## Signed macOS spoken replay

I ran two signed debug builds with the same LFM2-VL-450M model and the same
24 offline speech fixtures made with four full-precision voices. The app ran
`--benchmark-local-live LFM2-VL-450M-Q4_0 --fast --sustained --spoken-fixtures DIR --replay-fixtures --silent-replay --long-replay`.
The test exercised on-device recognition, synthetic screen frames, local
conversation history, neural synthesis and muted playback. Both builds
matched all 24 transcripts and passed all 24 answer checks.

| Kokoro pack | Median physical footprint | Peak physical footprint | Median cue end to playback | Longest delay |
| --- | ---: | ---: | ---: | ---: |
| Full precision | 880.9 MiB | 1,067.1 MiB | 1.558 s | 3.466 s |
| INT8 | 670.2 MiB | 802.9 MiB | 1.799 s | 3.975 s |

I sampled the app and descendants via macOS proc_pid_rusage every 400 ms
plus sampling time. The app alone peaked below 19 MiB physical in these
headless checks. External system speech services are excluded. Short peaks
can be missed. The builds used the same app executable and different
voice packs. Load varied between runs. The measured peak difference was
264 MiB. A separate six-turn compact replay with synthetic room noise passed
all six transcript and answer checks with a 1.933 s playback median. The full voice remains the default.
Neither run tested a physical microphone, live desktop capture or perceived
voice quality.

## Local list comparison

The compact model found the packaging project in the offline practice library
but initially failed to describe the next screen. For broad comparisons in
spoken English Guide, a fast macOS Vision scan now checks for list counters.
When a counter is present, the same temporary worker checks both views at
higher accuracy. It only reports a count change when the totals, row spacing
and surviving title agree. Unclear layouts fall back to model inference.
Two development attempts timed out during recognition. After separating the
fast and accurate request lifetimes, three consecutive signed runs passed
both typed questions on 1024 × 810 renders of the same practice page.
The comparison took 0.839–0.989 seconds. This checks one layout, not
general desktop reasoning or microphone input.
