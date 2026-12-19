# Voice Station desktop feature coverage

**19 December 2026 · Apple silicon build 0.3.0**

The reference is the public [Skydive product overview](https://openai.com/index/meet-skydive/),
[desktop guide](https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows)
and [interactive demo](https://learn.chatgpt.com/docs/features/skydive).
Voice Station is an independent implementation. The tests below establish specific behaviour.
Exact visual matching, live model quality and speed equivalence remain unverified.

## Getting started

Open **Live-Follow/VoiceStation.app** from the delivered files on the development Mac.
If you have the earlier version open, quit that copy before opening this one.
The local build uses the Mac's existing development identity. The Apple silicon disk
image is separately signed ad hoc and lacks notarization. Gatekeeper can block it.

Setup skips desktop sign-in checks. It offers local files, a custom API, manual providers
and the Demo model. Existing provider credentials and sign-ins stay unchanged.

Choose **Demo** for the first offline dry run. Choose a vision-capable planner in settings
for real tasks. Review the recipients before enabling capture.
Use **Guide** for a first task where all clicks should be yours.

To load a local GGUF or MLX folder, choose **Open models folder** on the first screen or in
**Settings → Models & folders**. Copy your files into `~/Library/Application Support/Voice Station/models/llm/`
and choose **Rescan → Load & use**. **Add folder…** reads an existing library in place.
For a GGUF vision model, keep the matching `mmproj` and all split files with it. You need
llama.cpp for GGUF or the appropriate MLX runtime for MLX. Ollama is optional.
Choose **Start Local Live** beside the loaded model. Alternatively select **Settings →
Voice → Live conversation** and use **Command–D** in the bar. Local Live uses the
active local planner. Apple on-device recognition needs Speech Recognition permission
and a supported language. You can also select a downloaded speech model or a local
Whisper server. Turn on **Speak replies** for the system voice.

Try “Where is the search field?” in Guide. Apple on-device speech can preview the
words in the bar as you talk. Wait for “Preparing speech…” to clear, then pause
after each request. The first words of a correction
can pause Drive. Only the completed request goes to the local planner. Use **Command–D**
to mute and keep typing. **Stop** ends the task and mic.

Press Escape to interrupt a spoken reply. By default Voice Station ignores microphone
input during playback. When wearing headphones, enable **Talk over replies** in the bar
menu or **Settings → Voice** during Local Live. This relies on you wearing headphones.
A detected output change or the end of Live turns it off and discards unfinished speech.

Recognised English questions such as “Show me how to change the font” limit a normal
typed or Local Live request to guidance for one turn. The selected control mode stays
in place. “Clear the pointer” and “Clear your drawings” clear the guidance layer.
Choose **Guide** to keep desktop input off for the entire session. Automatic detection
can miss a phrase, and hosted Live can begin before it has a transcript.
Local Live keeps the model loaded until the conversation ends, unless you explicitly
unload it or the engine exits. The normal idle timer then resumes.

Open **VoiceStation-Practice.html** in a browser to try a sample task. The source copy
is at `app/Fixtures/VoiceStation-Practice.html`. Ask “Where do I search for a project?”
Then mute and type “Which one is about packaging?” Look for Orchard. To test clicks in
an acting mode, ask “Star the Bluebird project.” Reset the page when finished.

**Early highlights on Mac.** Ask “Where is Bluebird?” or “Point to Orchard.” Voice
Station checks the next shared frame with Apple Vision. One matching label can light
up while you speak. Duplicates, uncertain matches and late results are skipped.
This brief highlight can be wrong and cannot activate a control. Qwen still receives
the finished request. Stop, Escape and a change to the shared screen dismiss it.

**Watch a label in Guide.** Type “Watch for Bluebird” or use on-device Apple
speech to say “Tell me when Bluebird appears.” Try filtering out Bluebird on the
practice page first, then clear the filter while the watch is running. Apple Vision
looks for a single clear match on shared frames for up to 45 seconds. The watch
can highlight and announce the label without clicking or asking a model. Use the
bar menu or “Stop watching” to cancel. A new task, muting the mic, a change of
capture scope or a privacy hold ends a running watch.

**Follow a changing screen.** In Local Live Guide, share a screen and leave the
microphone on. From the bar menu choose **Follow screen changes for 2 minutes** or
type “Follow my screen.” Apple on-device speech also understands that request.
Try filtering the practice page, wait for the description, then clear the filter.
The local vision model describes changes in short captions. **Speak replies**
reads them aloud. Choose **Stop following screen changes** or say “Stop following.”
A new question, a capture hold, switching the shared area, mute or Stop ends it too.

This mode runs one request at a time and combines rapid updates. Very small changes
may be skipped. It uses up to two reduced images per request and can describe the
current view alone when an earlier view has expired. It cannot issue desktop
commands. Avoid relying on these captions for exact values or time-critical alerts.

**Recent changes.** While still in Guide, star an item yourself and immediately ask
“What just changed on the screen?” A local planner can compare the latest image with
one distinct earlier image from the existing buffer. It allows up to five seconds
for a typed question and ten seconds for speech. New frames can replace the earlier
one sooner. Ask “How much did the number increase from the previous screen?” to
compare two displayed values. A local Apple Vision check can supply a second reading
when each image shows just one number. The planner still calculates the difference.
For up to three views in time order, ask “Walk me through the last few screen
changes.” The planner must accept multiple images. A display switch, changed capture area, privacy
hold or fresh session breaks continuity. With no suitable earlier frame the planner
receives only the current screen and is asked to say that it cannot verify a change.

**Quick read.** When two or three views each contain just one clear number,
Apple Vision can display the sequence before Qwen answers. The preview is temporary
and unspoken. It can be wrong. In Fast mode, earlier images for a comparison
have a maximum long edge of 896 pixels. The latest image stays at capture resolution.

**Microphone recovery.** An idle Local Live mic that stops delivering buffers gets
one restart attempt on the chosen input after three seconds. The original
twelve-second stop deadline remains in effect. Quiet rooms still produce buffers.
If speech resumes while the recognizer finishes the previous phrase, the app joins
the recording, up to 30 seconds. Mute or Stop discards unfinished input.

**Reading a response.** While a Local Live Guide answer is arriving, the bar
can display the first words with a trailing ellipsis. They may change. The app
waits for complete lines before speaking. The bar menu shows time to the first
words, when available, and time to the first complete answer. Both start at task
activation and exclude speech recognition and speaker startup.

Local Live also supports compatible loopback model servers. Check whether a server
you run forwards content elsewhere. Hosted Live uses a separate supported realtime
provider and its API key. Local Live won’t fall back to a hosted realtime service.

To connect another provider, choose **Add custom server…** on the first screen or
**Settings → Cloud & accounts → Add a connection → Custom server**. Select the API format,
enter the base URL and key if needed, then save. Pick a model or type an unlisted ID
and choose **Use model**. Screen tasks need image input. Custom servers must implement
one of the four supported streaming protocols.

## Controls and verified scope

| Area | macOS | Windows and Linux |
|---|---|---|
| Floating bar | SwiftUI in a nonactivating AppKit panel. Drag the rim to a top corner or centre. Hover to expand. The menu bar and shortcut toggle visibility. An optional Dock icon includes models, settings and stop controls. | Qt bar, three positions, compact mode, vector microphone and send controls, tray menu where available. |
| Keyboard | Fresh installs prefer Control–Space for the bar. Existing bindings stay. Command–D operates voice in the bar. Practice and Settings can remap the open shortcut. | Ctrl+D in the bar. Windows requests Ctrl+Shift+Space globally. Linux uses the tray and an in-app shortcut. Wayland stop support depends on the portal. |
| Asking and correcting | Speak or type, send an update while working, and type a follow-up while Live is muted. | Same conversation and steering protocol via a Rust client with a local service started by the bar. |
| Audio | One request, hold to talk, wake phrase, open microphone, Live, captions, spoken responses and audio device selection. Local Live with a loaded model or a loopback server, on-device recognition and system speech. | One request, wake phrase, open microphone, Live, captions and streamed hosted replies using the default devices. Local Live uses the configured local planner and speech model with written replies. |
| Local Live screen changes | In Guide, follow changes for up to two minutes, compare up to three views, or watch for one label for up to 45 seconds. Quick read can preview single numbers. | The macOS label watch uses Apple Vision. |
| Visual guidance | Animated pointer, labels, shapes, steps, notes and answer cards. Hover to dismiss a drawing or clear the layer. | Click-through overlays for full-display sessions. No private-window drawing layer or individual hover controls. |
| Control | Guide, dry run, background operation and permission-gated Drive. Tested Guide and Background in a real macOS fixture. | Interactive Drive consent and action confirmation. Headless Drive is refused. Background needs a named target. App and folder launching remains limited. |
| Takeover | Pending actions are cancelled. Use Continue to recheck the current screen. Stop ends the task and microphone. | Late batches are blocked until the pause arrives. Stop closes the session and both child processes. |
| Settings | Custom instructions, action pacing, Live update frequency, focus, history, privacy, memory and provider settings. | Custom instructions, pacing, voice mode, private app, update frequency, focus, recent transcript and selected Live provider. Other planner settings use the existing configuration. |
| Usage | Provider-reported tokens and frames when available. Optional time budgets for five-hour and weekly windows on this Mac. | Reported Live token totals when available. No cross-device allowance. |
| Delivery | Development app and self-contained disk image. | [Source setup](clients/README.md#desktop-controls). Existing MSI and AppImage builds are for the CLI. |

## Behaviour to keep in mind

- Minimising the bar preserves the draft and can leave the microphone running.
  Muting Live closes the microphone while screen updates may continue. Quit to end the app.
- A dry run prevents desktop input. With a hosted planner, a dry run can still send content
  to that provider. Demo uses a scripted model.
- Takeover requires an explicit continuation. A typed or Local Live correction can use the interrupted
  user request for up to two minutes. It asks for a fresh observation and does not replay
  a queue of clicks. Always check the outcome of an irreversible action.
- Adaptive and Fast change hosted screen cadence. In Local Live, Fast shortens the pause
  that ends an utterance and reduces the size of earlier views and automatic caption images. Deliberate,
  Balanced and Fast independently adjust spacing between actions. None changes a provider's
  inference tier. Starting before the end of speech depends on the chosen backend.
- User-defined Live time limits are off by default. When enabled they include muted time. Halfway review
  ends Live and preserves the draft. Acknowledging the notice allows a new session. The
  configured limit blocks a restart until the period resets or the setting changes.
- Voice Station has no access to Skydive's private model, ChatGPT sidebar, shared quota,
  credits, or billing. Provider usage and pricing apply independently.

## Verification

| Check | Result |
|---|---|
| Swift | 768 passed in the default run with the practice fixture. Six tests were skipped. Four of those passed in a separate run against native macOS windows. Two opt-in Keychain tests remain skipped. |
| Python | 5,107 passed and 45 skipped across the main run, a separate long timing test and subsequent focused runs. The final targeted run passed 548 tests with one skip. Ruff passed. |
| Local GGUF | The app scanner paired a two-part Qwen model with its vision file. The local server returned the search term and four button labels from a sample image. Cancellation and authenticated listing also passed. |
| Local Live | Two final speaker-to-microphone runs tested Fast and Standard modes. Both answered aloud before and after a mute cycle. The first question matched exactly each time and the second had a one-word substitution each time. |
| Image comparisons | 48 of 54 numeric checks and 18 of 18 automatic captions passed across nine runs. The last six runs passed all 36 numeric checks, including three views in order and an increase of 150. Four questions needed keyboard retries. |
| Live interruptions | Generated audio tested caption updates, early pause, whole-utterance retry, stale results after mute or Stop, and output changes. A simulated planner tried to click during a how-to turn. Only its explanation and pointer reached the client. A separate explicit request allowed the click. |
| Custom APIs | Local test servers accepted an unlisted model and image and returned streamed text in Chat Completions, Responses, Anthropic Messages and Gemini Native formats. |
| Rust workspace | 328 passed across two runs, including the long backtracking check. One timing test was ignored in the debug profile. The workspace formatting check flagged existing differences. The edited Rust files have the same formatting differences as before. |
| Desktop, Live, protocol, connection and privacy tests | Included in the Python run with Qt installed. Tests use simulated local and hosted service responses. |
| Label recognition | Apple Vision located Bluebird on a practice page and skipped duplicate Star labels. Eight watches detected 675 appearing in a captured panel without starting a planner task. |
| Screen comparison | Tests checked the two- and three-image requests, single-image follow-ups and rejection of expired or out-of-scope images. Repeated idle frames are skipped. A return to a previous value is preserved. |
| Practice screen | On two offline 1024 × 810 browser renders, Qwen identified Orchard and the Starred filter with Bluebird. Fast and Standard modes also described the filtering and restoration automatically. |
| Native macOS Guide | The pointer landed on the search field. The label appeared below the field and the outline surrounded it. The scripted click and typing never reached the app. |
| Input safeguards | The client checks frame geometry again before sending queued input. Tests covered target changes, holds, stale drag destinations, and releasing held input. On a real fixture, the topmost menu and popover took priority, the password field was omitted, and suspending the app held capture. |
| Native macOS Background | Entered “Jev” and pressed Search via Accessibility. Read back “Results for Jev”. Foreground app unchanged. |
| Private capture | In one sample per native test, 0.00% of pixels outside the target were lit above the test threshold with a two-pixel edge allowance. This samples two frames. |
| Package | Mounted read-only. Signature and build-path checks passed. Bundled Python 3.13.18 completed a five-step offline dry run. The separate local build also passed. |
| Windows and Linux | Rust target checks passed for x86_64 Windows MSVC and GNU/Linux. Both controls completed a simulated task and Live follow-up on macOS with fake devices. |

Natural conversation with a person, actual Whisper model transcription, hosted voice and planner calls,
MLX inference, foreground Drive in user applications,
native Windows and Linux desktops, and a side-by-side Skydive comparison remain untested.
The Linux cross-check excludes the optional PipeWire build. Screen guidance depends on the loaded model. The Qwen test checked the text and command types. It did not score pointer placement.

## Local Live on Qwen

The development-signed diagnostic used the installed Qwen4 35B A3B UD Q5_K_XL GGUF,
its vision projector, llama.cpp and the bundled local service. ScreenCaptureKit
captured the app’s own 512 × 288 panel. The Mac played synthetic speech through
its speakers. Apple Speech processed the microphone input on device. The test
kept no recording. The results below come from the diagnostic, separate from the
release app.

The table covers the final Standard run. Model loading took 4.03 seconds and is
excluded. For speech, timing starts when the Mac finished playing the question.
For typing it starts when the client sent the request. **Quick read** is a local
Apple Vision estimate. **Draft** is Qwen’s provisional text. **Answer** is the
first complete line. **Voice** records the system speech start event.

| Request | Input | Quick read | Draft | Answer | Voice |
|---|---|---:|---:|---:|---:|
| Read 284 | Typed | — | 2.09 s | 2.14 s | — |
| 438 → 762 | Spoken, exact | 1.29 s | 2.43 s | 3.00 s | 3.03 s |
| 591 → 762 | Typed | 1.18 s | 1.99 s | 2.63 s | — |
| 762 → 438 | Spoken, variant | 1.52 s | 2.50 s | 3.08 s | 3.08 s |
| Increase of 150 | Typed | 0.65 s | 2.69 s | 3.19 s | — |
| 410 → 762 → 230 | Typed | 0.63 s | 3.39 s | 4.32 s | — |

**Recognizing speech.** All nine attempts at “What changed on the screen?”
matched exactly. After a mute cycle, all six attempts at “Compare this screen
with the previous one” missed one word. Four strict checks retried by keyboard.
The final two routing checks allowed “the screen” and “my screen” and both
completed using speech alone. Those two transcripts still count as inexact.
The test closed and reopened the microphone between questions. It did not
exercise long, uninterrupted conversation with a person.

**Time to hear a response.** With Fast enabled, playback started 4.02 and
2.42 seconds after the two questions ended. With Standard, playback started at
3.03 and 3.08 seconds. The matching transcripts and accepted variants arrived
in 105 to 472 milliseconds in these two runs. Earlier spoken replies took as long
as 8.46 seconds to start. Speed varied with system load and the model’s reply.

**Comparing views.** An early short prompt missed four of six numeric checks.
The next two runs each missed the three-view check, once with no usable answer.
Restoring fuller instructions and checking simple digits on all three images
was followed by 36 successful numeric checks in six runs. Those include four
keyboard retries. Median time to the first complete line was 2.83 seconds
across the 36 checks. Apple Vision gave a separate early reading in 29 checks
with a median of 0.82 seconds. On busy pages a reading may never appear.

**Following changes.** Qwen correctly described both number changes in all
nine runs without a new prompt. In the last six runs the median caption took
2.95 seconds after frame submission, ranging from 2.87 to 4.89 seconds.
The single-label watch is separate. It matched 675 on eight runs in 0.011 to
0.289 seconds from delivery of the new frame. That excludes screen capture.

**A busier page.** The client received 1024 × 810 browser renders of the practice
page, first showing all projects and then showing only starred Bluebird.
On four runs Qwen identified Orchard as the packaging project in 4.78 to 5.38
seconds and described the change in 7.18 to 8.64 seconds. In the two runs with
Follow enabled, Qwen also described the filter appearing and all projects
returning without any question. Fast captions took 5.67 and 5.73 seconds.
Standard captions took 8.98 and 9.67 seconds. Each mode had one sequence.
The test did not operate a browser or measure the time spent capturing a page.

These measurements cover controlled views and short turns. The app samples
approved images and can skip intermediate changes. Exact microphone recognition,
open-ended vision accuracy and speed parity with Skydive remain unverified.

## Offline voice timing

Milliseconds from the end of recorded speech. Each pair is the median and 95th percentile.
The benchmark uses prerecorded audio, the real session and safety code, a simulated screen
and seeded recognition, planner and decision delays. These timings describe this fixture
only. Five runs per case give a limited picture of variation.

| Scenario | First feedback | Completed | Passed |
|---|---:|---:|---:|
| Search | 820 / 853 | 3,148 / 3,193 | 5/5 |
| Answer | 819 / 863 | 2,651 / 2,709 | 5/5 |
| Scroll | 856 / 877 | 878 / 899 | 5/5 |
| Find | 808 / 837 | 3,917 / 4,022 | 5/5 |
| Click | 807 / 840 | 2,972 / 3,197 | 5/5 |

## Repeat the checks

Run from the repository root. The fixture scripts need the local build, screen recording and
accessibility permissions. They launch a disposable app, use private capture, run the
scripted service on loopback and terminate only the processes they started. For the optional
Vision check, set `VOICE_STATION_PRACTICE_SCREEN` to a 1024 × 810 PNG of
`app/Fixtures/VoiceStation-Practice.html` at default zoom with no browser chrome.

```sh
make app
app/scripts/test.sh
.venv/bin/python -m pytest -q
VOICE_STATION_PYTHON="$PWD/.venv/bin/python" cargo test --locked --manifest-path clients/Cargo.toml --workspace
app/scripts/e2e_guide.sh
app/scripts/e2e_background.sh
VOICE_STATION_LIVE_AX=1 VOICE_STATION_E2E_GUIDE=1 VOICE_STATION_E2E_TRANSIENT=1 app/scripts/test.sh --no-parallel --filter 'SecureFieldMaskLiveTests|GuideEndToEndTests|TransientTargetsEndToEndTests'
.venv/bin/python scripts/bench_speed.py --runs 5 --seed 1 --scratch .scratch/voice-timing
scripts/build_dmg.sh --check
```


### Repeat Local Live with an installed model

The benchmark runs only in a signed debug app. Use a development checkout with
the local service set up by `make app` and quit any other Voice Station copy
before testing. Set `MODEL` to the unique model name shown by the scanner. macOS
14.4 or newer supports the optional test window. The benchmark never requests
general screen access. On-device English recognition must be available. The
preflight can show system permission prompts. The benchmark opens the
mic for about eight seconds or until a match, plays a question and speaks the answer. Omit
`--microphone` to type all prompts. The benchmark prints its result to the
specified log. An error count or code above zero means a failed check.
Use `--check-watch` for a label transition and `--check-follow` for two automatic
screen descriptions. Add `--conversation` with `--microphone` for a second spoken
question after muting and resuming. Each spoken turn opens the mic separately.
Add `--fast` for a shorter pause. By default the speech test requires the exact words.
Add `--comparison-variants` to also test the two allowed substitutions of “the screen”
or “my screen” in the second question. The test reports `variants` separately and
keeps `mic_match` false for any substitution. A successful routing check can therefore
have a failed exact transcript check.
A failed microphone match retries the question by keyboard and counts as an error.

```sh
VOICE_STATION_CONFIG=debug VOICE_STATION_SIGNING=stable VOICE_STATION_BUILD_OUT="$PWD/app/build-diagnostics" app/scripts/bundle.sh
APP="$PWD/app/build-diagnostics/VoiceStation.app"
MODEL="Qwen4-35B-A3B-abliterated-UD-Q5_K_XL"
LOGDIR="$(mktemp -d)"
open -n -W --stdout "$LOGDIR/preflight.log" "$APP" --args --check-local-voice --request-permissions
cat "$LOGDIR/preflight.log"
open -n -W --stdout "$LOGDIR/test.log" "$APP" --args --benchmark-local-live "$MODEL" --microphone --conversation --comparison-variants --fixture-window --check-watch --check-follow --fast
cat "$LOGDIR/test.log"
```

For the additional practice checks, save browser renders of the offline practice
page at 1024 × 810 as `before.png` after reset and `after.png` after starring
Bluebird and selecting Starred. Put both in one directory. In the last command
replace all options after the model name with `--practice-pages` and the
absolute path of that directory. This uses typed questions and the two local files.
Add `--check-follow` to first send the unfiltered, filtered and restored views in
sequence and wait for two automatic captions. Inspect the responses as well as
the keyword checks.
