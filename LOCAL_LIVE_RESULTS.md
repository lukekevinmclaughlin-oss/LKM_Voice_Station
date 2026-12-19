# Voice Station · Local Live on Qwen

19 December 2026 · macOS · M1 Max with 64 GB unified memory

## Local Live update

The **Qwen4-35B-A3B-abliterated-UD-Q5_K_XL** model, its vision projector, Apple on-device speech and the offline Heart voice ran on the development Mac. The signed debug app used synthetic cards, an offline practice page and six generated Bella questions. The benchmark accepts only exact matches to these known questions. It counts every miss, allows no keyboard retry during a sustained run and saves no mic recordings or room transcripts.

### Microphone and conversation

| Test condition | Questions recognized | Answers passing the content check | Median time to playback |
| --- | ---: | ---: | ---: |
| Speaker to built-in mic at 46% before filtering | 0/6 | 0/6 | No replies |
| Same prerecorded challenge with added tones and noise, high-pass alone | 2/6 | 1/6 | One timed reply |
| Same added noise with spectral filtering | 6/6 | 6/6 | 2.245 s |
| Speaker to built-in mic at 46% with filtering | 2/6 | 2/6 | 8.627 s across two replies |
| Speaker to built-in mic at 53% with filtering | 1/6 | 1/6 | 4.473 s for one reply |
| Direct replay during compilation | 12/12 | 12/12 | 5.819 s |
| Direct replay after compilation | 12/12 | 12/12 | 3.162 s |
| Filtered noise replay after compilation | 6/6 | 6/6 | 4.271 s |
| Fast, speaker to built-in mic at 46% after compilation | 0/6 | 0/6 | No replies |
| Adaptive, speaker to built-in mic at 46% after compilation | 0/6 | 0/6 | No replies |

In the second 12-turn run the median time from submitting a recognized question to the model’s first complete reply was **2.056 seconds**. The first playback callback ranged from **1.931 to 5.657 seconds** after clip end. The longest wait was for a visual comparison. Four single-number previews took 0.504 to 0.531 seconds from submission. The two comparisons previewed in 0.759 and 0.786 seconds. The number labels heard during compilation were absent on this run. Other jobs remained active, so the two runs cannot establish a controlled speedup.

The microphone remained open across all six questions in each physical run. The first two filtered physical runs each blocked an extra recognition outside the prompt window. This restriction belongs to the test harness. Real speech does not have a list of expected phrases. Speaker volume returned to 12% after each run. Input volume stayed at 50%. The 53% run measured a median of −37 dBFS across all mic frames. Several questions were close to the observed background level. More volume did not solve that problem. In the later Fast run the first two questions produced only their opening two words. All six missed the exact-match check. Adaptive also missed all six. Its longer pause did not solve the problem. The longest gap between mic callbacks was 114 ms in both final tests. Neither final physical run sent a question to Qwen. These tests use audio played through the same laptop’s speakers. Human microphone performance is still unverified.

The replay clocks run from clip end to the first playback callback. The microphone clocks use the prompt player’s completion callback. A prompt recognized before its end marker can leave the interval unmeasured. Missing values in the CSV are not zeroes. The 12-turn replay changed the card values and direction of change mid-session. Two recalled values had an extra “Say” before the correct number. A subsequent change removes that label from standalone numeric prose. The results are small samples on a busy machine. They do not measure conversational quality with a human speaker.

### Screen checks

- The six ScreenCaptureKit card checks passed, including a decrease, arithmetic and a three-view sequence. Multi-image Quick read appeared in 0.255 to 0.856 seconds. Complete model replies took 2.225 to 3.585 seconds after submission. A preview is an OCR estimate. Qwen still checks the images.
- A practice run missed the remaining project’s name. Another timed out on the second caption. The subsequent run passed both automatic descriptions, answered “Orchard” and resumed descriptions within the same two-minute grant. Qwen identified the Starred filter and Bluebird. The two typed answers took 6.121 and 11.659 seconds. A separate automated test checked that only the current view reaches the model when the reference is older than ten seconds.
- With a fixture planner, Guide found the search field without changing the form. Background control entered a query and read its result. Both sampled frames had 0.00% lit pixels outside the fixture. These checks cover app behaviour with scripted actions. They do not measure Qwen’s ability to choose actions.

### Release checks

The production bundle passed deep signature verification and the offline self-test. A source comparison matched all 110 Python service files and the neural speech worker. The disk image passed its five-step dry run but Gatekeeper rejected its ad hoc signature. Use the separate development-signed app on the build Mac.

The Swift suites passed with five skips. The broad Python run passed 5,135 checks with 49 skipped. It started before the last two regression tests were added. The 243 focused Python checks on the final source included worker cancellation, single-use OCR, empty history and a long pause between views. All four Rust protocol checks passed. Swift lint and Ruff lint passed. Ruff’s full formatting check still reports the same 32 files as before this batch. The noise challenge uses fixed synthetic tones plus broadband noise and is separate from the room tests. The shipped app has no benchmark entry point.

## Previous source checkpoint

The signed debug benchmark passed **12 of 12** recorded prompts and answer checks in one continuous Qwen session. The second set used different numbers and a decrease. Median time from the end of recorded input to the start of playback was 2.877 seconds. Two earlier prompt experiments failed four and one of six answer checks respectively.

The subsequent physical microphone run captured **4 of 6** questions exactly at 35% speaker volume. Two answers passed. It missed the first and last cues, and the two history checks failed. The median of 1.203 seconds across the four spoken answers includes incorrect answers. Room reliability and response quality remain open.

The Swift suite passed with five skips. The 238 focused Python checks included 14,400 synthetic screen updates over eight simulated hours. The simulation covers frame retention and privacy boundaries. An eight-hour wall-clock run with live audio and a model is still outstanding.

The checkpoint adds microphone restart, a warning for sustained digital silence and optional screen following across questions. The new follow mode passed unit tests. Its end-to-end practice check was deferred at the checkpoint. The release package described below predates these changes.

## Earlier six-turn build

The recorded six-turn conversation passed all six checks. The physical microphone test passed five. The main release risks are quiet speech, response times under load and performance over long sessions. These tests do not establish parity with another product.

## Try it on this Mac

Open the development-signed **VoiceStation.app** in the delivery folder. If another copy is running, quit that copy first. Choose your existing Qwen model and select **Local Live** and **Guide**. With the mic idle, choose **Settings → Voice → Input level → Check microphone**. Stay quiet for one second, then speak normally for four seconds. The check compares levels without storing or transcribing sound.

For everyday conversation, try **Adaptive** first. **Fast** shortens the pause and reduces image size for broad questions. Choose **On this Mac → Auto** for Heart in English. With the system default input, **Reduce echo** is optional. Leave it off when testing the mic using speech played by the same Mac. No system volume changes are needed for normal use.

Ask about a visible detail, then change the screen. Ask “What changed?” followed by “What was there before?” and “What did I ask first?” The bar menu shows answer and playback times. **Start fresh conversation** clears the current Guide context while keeping the model loaded. “Say that again” only repeats the last Guide answer.

## What was measured

The signed debug benchmark loaded **Qwen4-35B-A3B-abliterated-UD-Q5_K_XL** with its image projector through llama.cpp. The model occupied 44,101,803,040 bytes on disk. A local service handled requests, Apple Speech transcribed on device and the bundled Heart voice spoke replies. The questions used a locally generated Bella voice. The model weights are separate from the app. No Ollama installation was used.

The physical run opened the built-in microphone once, played all six prompts through the built-in speakers, and captured a private test panel with ScreenCaptureKit. A separate replay fed the same audio directly into speech processing. Neither run used keyboard retries. Only an exact match to the expected question could reach Qwen in this test. No mic recording was saved.

| Test | Result | Timing in seconds |
|---|---|---|
| Built-in speakers at 46% to built-in mic | 5 of 6 exact prompts. All five accepted questions answered correctly. | Median 3.011 to playback across five answers. Longest gap between mic buffers 0.111. |
| Latest direct audio replay | 6 of 6 exact prompts and 6 correct answers | Median 6.305 to playback. Model ready at 19.815 after launch. |
| ScreenCaptureKit panel, typed questions | 6 of 6 numeric checks, including three views in order and an increase of 150 | First complete line in 3.906–7.341. Label watch matched in 0.026 without a model task. |
| Offline practice page, typed questions | 2 of 2 keyword checks | 2.808 to identify Orchard and 5.419 to describe the Starred filter and Bluebird. |
| Automatic descriptions of page changes | 2 of 2 keyword checks | 3.992 and 3.781 to caption the filtered and restored states. |

### Time from the end of the question to the start of playback

| Question and expected result | Physical mic | Direct replay |
|---|---:|---:|
| Read 284 | 3.243 s | 3.980 s |
| Identify blue | 2.061 s | 3.070 s |
| Describe 438 changing to 762 | 6.414 s | 5.328 s |
| Recall the previous number, 438 | 3.011 s | 7.507 s |
| Recall the first number, 284 | 2.625 s | 7.282 s |
| Read the new number, 375 | Missed | 7.723 s |

The microphone clock starts when the prompt player reports completion. Replay uses the end of the input clip. Both stop at the playback callback. Both methods use software timestamps. Neither measures when sound reaches a listener. The app's own timer starts when a task becomes active and excludes recognition. Builds and tests ran concurrently on a heavily loaded Mac. These small runs cannot establish a typical latency, a speedup or a difference between the two input methods.

### Failures and changes

- Earlier speaker tests at 31% captured zero of six questions exactly. The level had changed to 66% before the approved 46% run. It was restored to 66% immediately afterward and verified. Input volume stayed at 50%.
- On the last physical turn the recognizer returned the first five words of “What number do you see now?” The benchmark rejected it. The cause cannot be established from levels alone. The subsequent build protects up to 160 ms of quieter speech following a measured quiet lead-in. Synthetic tests cover quiet endings, isolated clicks, silence and constant noise. Replay passed after that change. A second physical test is still needed to verify the change in the room.
- An earlier replay returned 284 when asked for the previous number. The guide now distinguishes its first exchange from the most recent screen change. The two subsequent replays answered all six correctly. A previous three-view panel trial also missed a response.
- Practice screens were 1024 × 810 renders of the bundled page. Keyword and number checks do not measure conversational quality or general desktop accuracy. One response correctly named Orchard in a full sentence despite the request for just the name.

## Other checks

- The macOS Swift run reported 326, 351 and 122 tests across three targets with five skips and no failures. The new quiet-ending regression passed.
- The broad Python run passed 5,125 tests with 49 skipped. A separate 272-test run included the slow gate case omitted from that sweep. All 233 focused tests passed after formatting. Runs overlap and should not be added together.
- Four Rust protocol tests passed. Swift lint, Ruff lint on changed Python files and Git whitespace checks passed. The repository already has formatting differences under Ruff. Formatting was limited to edited sections.
- With a fixture planner, Guide located the search field without changing the form. Background control entered a query, clicked Search and read the expected result without taking foreground focus. Both isolated captures measured 0.00% lit pixels outside the fixture. These two scenarios did not use Qwen to plan actions.
- The production app passed deep signature verification and the bundled service matched the Python source. The disk image mounted read-only and passed the bundled interpreter check, onboarding, disclosure gate and dry run on an isolated path. Gatekeeper rejected the ad hoc copy during assessment. Use the separate development-signed app on the build Mac.
- The debug benchmark and production app are separate builds. Only the debug build accepts benchmark flags. See the [repeat instructions](SKYDIVE_PARITY.md#repeat-local-live-with-an-installed-model).

## Still unverified

The one-second simple and three-second complex response targets remain unmet. Further testing needs live human speech across rooms and devices, measured wake and interruption timing, long calls and an eight-hour stability run. Broader desktop accuracy, voice preference, Windows behaviour and a controlled comparison with ChatGPT Skydive remain unverified. The local development build and ad hoc disk image are for testing on this Mac. The disk image is not notarized.
