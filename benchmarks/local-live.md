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
