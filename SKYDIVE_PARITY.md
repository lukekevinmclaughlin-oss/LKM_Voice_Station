# Voice Station desktop feature coverage

**20 December 2026 · Apple silicon build 0.3.0**

The reference is the public [Skydive product overview](https://openai.com/index/meet-skydive/),
[desktop guide](https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows)
and [interactive demo](https://learn.chatgpt.com/docs/features/skydive).
Voice Station is an independent implementation. The tests below establish specific behaviour.
Exact visual matching, live model quality and speed equivalence remain unverified.

## Getting started

Open **Live-Conversation-v6/VoiceStation.app** from the delivered files on the development Mac.
If you have the earlier version open, quit that copy before opening this one.
The local build uses the Mac's existing development identity. This delivery
contains a signed app for this Mac. It has not been notarized for distribution.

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
Whisper server.

**Recognise Voice Station.** The app icon, window headers and annotation
labels use Halo’s ring and centre dot. The idle menu bar uses the macOS
tint. A running task or an open microphone adds a badge and uses cobalt.

**Find the pointer.** Halo marks the target with a centre dot. It rests near
the lower right of the main display by default. Click **Follow** beside the
microphone or right-click the menu-bar icon and choose **Follow my cursor**.
Setup, Task details and General settings share that switch. A saved choice
survives a restart. To hide Halo, turn off **Settings → General → Show the
companion overlay**.

**Wake phrase.** Choose **Settings → Voice → Wake phrase** to use “Station”.
Try “Station, open Safari” or say “Station” and give the request within ten seconds.
Voice Station keeps your custom phrase and current microphone mode.

**Hear a reply.** In **Settings → Voice**, enable **Speak replies** and use
**On this Mac**. On English systems, **Auto · Heart · Neural** uses the bundled
Heart voice. Try **Play a test reply** or switch to Bella, Sky or Fenrir.
Explicit choices and quiet sessions still apply. The local voices require no key
or network. Automatic selection uses an installed macOS voice for other languages.
An installed voice also takes over if neural speech is unavailable.

**Continue a conversation.** Ask “What was the previous number?” after a screen
change, then “What was the very first number?” Local Live in Guide uses up to 12
recent exchanges and the first exchange within 3,600 characters for follow-ups.
Screen comparisons skip that context. Stopping Local Live, a privacy hold or a
change in the shared area clears the buffer. Choose **Start fresh conversation**
in the bar menu to clear the context while keeping the model loaded. Saved history
and preferences stay in place. “Say that again” repeats the last Guide answer
without rerunning an action or calling the model. With an empty conversation,
Guide reports that it has no earlier answer to a direct recall question.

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
When the previous view is over ten seconds old, the model gets only the current
view and a request to describe its contents. A new question ends standard following. **Keep following after questions for 2 minutes**
pauses descriptions during a question and resumes after a successful answer, within
the same two minutes. A capture hold, switching the shared area, mute or Stop ends either mode.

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
and unspoken. It can be wrong. In Fast mode, a broad two-screen comparison
uses images up to 672 pixels on the long edge and only returns text. For a sequence
or a “how much did the …” comparison, the latest image keeps its resolution and
older views use up to 896 pixels. For a broad comparison or automatic caption,
Fast can focus both views on the same region if it includes every changed
pixel plus a margin and reduces the combined preview area by at least 20%.
This applies only to descriptive answers. Original frames stay in the
session buffer. Fast uses up to 640 pixels for automatic
descriptions. Choose Standard for fine detail.

**Reading a changing selection.** In Fast Local Live Guide, ask “Which filter
is selected?” Then change it and ask “And now?” The app uses the current
image and the last explicit reading question, without the previous label.
You can repeat this after another change. A different question, missing
answer, capture hold or new sharing scope breaks this chain. These short
follow-ups also work for simple readings such as “What number do you see?”
They cannot replay an action. Use “What did I ask you first?” for recall.

**Exact numeric recall.** In Fast Guide, “What was the previous number?”
can use the earlier value in the last reported transition. The service
requires a complete ordered pair or a simple statement of the change and
a matching record of the values. A separate change between named colours
can accompany that statement. “What was the first number?” can use
the first answer if it was a single number and the question asked for
one. This also covers matching prices, scores and totals. Other questions
still use the model or the existing missing-history response. A direct
reading is speech only. It never uses provisional OCR, reads a new screen
or triggers a desktop command.

**Microphone recovery.** Apple on-device speech adapts to steady background sound
and keeps a short lead-in for soft starts. It allows a brief pause after an
unfinished phrase such as “what number do”. A microphone format change rebuilds
the converter and discards residual data from the old format. A sample gap
of at least 120 ms or a clock reversal of more than 10 ms also discards
partial speech, even if callbacks arrive on time. An idle Local Live mic
that stops delivering buffers gets
one restart attempt on the chosen input after three seconds. The original
twelve-second stop deadline remains in effect. Quiet rooms still produce buffers.
If speech resumes while the recognizer finishes the previous phrase, the app joins
the recording, up to 30 seconds. Mute or Stop discards unfinished input.
With speakers, the start of playback also discards unfinished Apple dictation
so that words from before and after the reply cannot form a new request.
On macOS 26 or newer, if the selected language already has an Apple
SpeechTranscriber model installed, Guide uses a longer pause in noisy rooms
and can check the entire utterance on device. With moderate background sound,
Fast Guide allows up to 160 ms longer for soft endings. It requests a second
reading in this range only if the stream detected words. An empty recognition issues
no request. Changing to an acting mode keeps the existing speech path.

**Reading a response.** While a Local Live Guide answer is arriving, the bar
can display the first words with a trailing ellipsis. They may change. The app
waits for complete lines before speaking. The bar menu shows time to the first
words, when available, and time to the first complete answer. Both start at task
activation and exclude speech recognition and speaker startup. Neural playback
has a separate timing from task activation. After three answers, the menu shows
a rolling median over at most 20 completed answer lines. These numbers stay in
memory until you end or reset the conversation.

For one clear number or a pair of different numbers, the local neural
voice can prepare audio while the model checks the images. The final
answer must match the single reading exactly or the predicted sentence
“The number changed from X to Y” with an optional final period. Reversals,
qualifications and other wording get fresh audio. Stop, mute and privacy
holds clear prepared readings. No provisional answer is played.

**Quiet and noisy rooms.** Local Live filters low-frequency rumble and adjusts
its speech threshold to the input. Audio gaps of 800 ms or more discard any
unfinished command. With the system default input, **Settings → Voice → Reduce
echo** opts into macOS voice processing. Choose this before starting Live. It
can affect other apps’ sound. Headphone interruption remains a separate choice.

**Local models.** If the estimated memory use exceeds the budget, the model
list suggests a smaller context when one fits. The choice applies to future
loads. GGUF shards and projector sizes are checked again before launch.
If a server redirects the model list request, enter its final base URL.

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
| Audio | One request, hold to talk, wake phrase, open microphone, Live, captions, spoken responses and audio device selection. Local Live with a loaded model or a loopback server, on-device recognition and offline neural English or installed system voices. | One request, wake phrase, open microphone, Live, captions and streamed hosted replies using the default devices. Local Live uses the configured local planner and speech model with written replies. |
| Local Live screen changes | In Guide, follow changes for up to two minutes, compare up to three views, or watch for one label for up to 45 seconds. Quick read can preview single numbers. | The macOS label watch uses Apple Vision. |
| Visual guidance | Halo cursor with a centred dot and a transparent ring interior, labels, shapes, steps, notes and answer cards. Hover to dismiss a drawing or clear the layer. | Click-through overlays for full-display sessions. No private-window drawing layer or individual hover controls. |
| Control | Guide, dry run, background operation and permission-gated Drive. Tested Guide and Background in a real macOS fixture. | Interactive Drive consent and action confirmation. Headless Drive is refused. Background needs a named target. App and folder launching remains limited. |
| Takeover | Pending actions are cancelled. Use Continue to recheck the current screen. Stop ends the task and microphone. | Late batches are blocked until the pause arrives. Stop closes the session and both child processes. |
| Settings | Custom instructions, action pacing, Live update frequency, focus, history, privacy, memory and provider settings. | Custom instructions, pacing, voice mode, private app, update frequency, focus, recent transcript and selected Live provider. Other planner settings use the existing configuration. |
| Usage | Provider-reported tokens and frames when available. Optional time budgets for five-hour and weekly windows on this Mac. | Reported Live token totals when available. No cross-device allowance. |
| Delivery | Development-signed app for this Mac. | [Source setup](clients/README.md#desktop-controls). Existing MSI and AppImage builds are for the CLI. |

## Behaviour to keep in mind

- Minimising the bar preserves the draft and can leave the microphone running.
  Muting Live closes the microphone while screen updates may continue. Quit to end the app.
- A dry run prevents desktop input. With a hosted planner, a dry run can still send content
  to that provider. Demo uses a scripted model.
- Takeover requires an explicit continuation. A typed or Local Live correction can use the interrupted
  user request for up to two minutes. It asks for a fresh observation and does not replay
  a queue of clicks. Always check the outcome of an irreversible action.
- Adaptive and Fast change hosted screen cadence. In Local Live, Fast shortens the pause
  that ends an utterance and reduces the size of comparison and automatic caption images. Deliberate,
  Balanced and Fast independently adjust spacing between actions. None changes a provider's
  inference tier. Starting before the end of speech depends on the chosen backend.
- User-defined Live time limits are off by default. When enabled they include muted time. Halfway review
  ends Live and preserves the draft. Acknowledging the notice allows a new session. The
  configured limit blocks a restart until the period resets or the setting changes.
- Voice Station has no access to Skydive's private model, ChatGPT sidebar, shared quota,
  credits, or billing. Provider usage and pricing apply independently.

## Verification

The tables below record earlier builds, including the Station wake phrase
checkpoint. For the current measurements see the [Local Live test report](LOCAL_LIVE_RESULTS.md).

| Check | Result |
|---|---|
| Swift | 782 passed with the practice fixture. Six opt-in tests were skipped. Four native window checks passed on the preceding build. |
| Python | 146 passed and one skipped in the wake phrase batch. Ruff passed. Earlier focused runs recorded 1,129 passes and two skips. |
| Wake phrase | Simulated transcripts tested a direct request, wake alone, the ten-second window and word boundaries. Saved custom phrases persisted. The signed client and packaged service both default to Station. |
| Local GGUF | The app scanner paired a two-part Qwen model with its vision file. The local server returned the search term and four button labels from a sample image. Cancellation and authenticated listing also passed. |
| Local Live | All 12 questions in the last two six-turn runs matched exactly. All 12 answers passed the number or colour checks and played aloud. Earlier tests had microphone misses, including a failed session at high input levels. |
| Earlier image comparisons | 48 of 54 numeric checks and 18 of 18 automatic captions passed across nine runs. The last six runs passed all 36 numeric checks, including three views in order and an increase of 150. Four questions needed keyboard retries. |
| Live interruptions | Generated audio tested caption updates, early pause, whole-utterance retry, stale results after mute or Stop, and output changes. A simulated planner tried to click during a how-to turn. Only its explanation and pointer reached the client. A separate explicit request allowed the click. |
| Custom APIs | Local test servers accepted an unlisted model and image and returned streamed text in Chat Completions, Responses, Anthropic Messages and Gemini Native formats. |
| Rust workspace | 328 passed across two runs, including the long backtracking check. One timing test was ignored in the debug profile. The workspace formatting check flagged existing differences. The edited Rust files have the same formatting differences as before. |
| Desktop, Live, protocol, connection and privacy tests | Included in the Python run with Qt installed. Tests use simulated local and hosted service responses. |
| Label recognition | Apple Vision located Bluebird on a practice page and skipped duplicate Star labels. Eight watches detected 675 appearing in a captured panel without starting a planner task. |
| Screen comparison | Tests checked the two- and three-image requests, single-image follow-ups and rejection of expired or out-of-scope images. Repeated idle frames are skipped. A return to a previous value is preserved. |
| Practice screen | On two offline 1024 × 810 browser renders, Qwen identified Orchard and the Starred filter with Bluebird. Fast and Standard modes also described the filtering and restoration automatically. |
| Cursor controls | The status and Dock menus shared the saved Follow preference. Tests covered a parked start, resuming follow, guidance holds, display changes and cancelled previews. |
| Halo cursor | Pixel checks verified the open ring and fixed centre dot in all eight states at 1× and 2×. A separate render tested the target on a display with a negative horizontal origin. The system mouse cursor is unchanged. |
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

## Earlier Local Live results on Qwen

A development-signed diagnostic used the installed Qwen4 35B A3B UD Q5_K_XL GGUF,
its vision projector, llama.cpp and the local service. ScreenCaptureKit captured a
512 × 288 test panel. The Mac played six fixed questions through its speakers
with the microphone open. Apple Speech recognised them on device. Heart spoke
each reply. No microphone audio was saved. These were scripted questions. The runs preceded the Halo cursor change.

Each final run tested number and colour recognition, a two-image change from
438 to 762, recall of the previous and first numbers, then a fresh reading of
375. There were no keyboard retries. Times below start when the app accepted
the transcript. They exclude speech recognition and model loading. **Answer**
measures the first complete line. **Voice** measures the start of playback.

| Mode | Exact prompts | Answers passed | Median answer | Median voice | Slowest voice |
|---|---:|---:|---:|---:|---:|
| Fast | 6/6 | 6/6 | 1.79 s | 3.29 s | 7.15 s |
| Standard | 6/6 | 6/6 | 1.68 s | 2.67 s | 5.07 s |

**Timing.** Across both runs, the median answer took 1.77 seconds and the median
voice start took 3.09 seconds. The longest waits came from the two-image answers.
The longest gap between microphone buffers was 124 ms. The Fast run overlapped
with packaging. Qwen became ready about 43 seconds into that run and about six
seconds into Standard. Two runs cannot establish which mode is usually faster.

**Earlier attempts.** Of 41 attempted spoken turns on earlier iterations, 26
passed. There were 13 missed cues and one incorrect answer. One run with high
input levels stopped during its fifth question and never attempted its sixth.
Quiet cues also caused misses. The attached CSV includes these attempts. The
results do not establish reliability for arbitrary rooms, accents or long calls.

**Practice page.** Two Fast runs used 1024 × 810 renders of an offline project
page. Qwen identified Orchard in 4.64 and 4.68 seconds. Asked what changed after
filtering, it described the Starred filter and Bluebird in 4.00 and 4.47 seconds.
The same typed comparison took 7.18 and 7.75 seconds on the previous Fast build.
These times start at submission. The test did not include live browser capture.

**Following changes.** All four automatic captions identified filtering or
restoration in 4.37 to 5.28 seconds from frame delivery. This is a small sample.
Fast can miss fine detail, and rapid screen changes can merge. A live conversation
with a person and a timed comparison with Skydive still need testing.

## Offline voice timing

Earlier simulated benchmark in milliseconds from the end of recorded speech. These figures exclude the new neural voice. Each pair is the median and 95th percentile.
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
In that mode, a failed microphone match retries the question by keyboard and counts as an error.

For a separate six-turn test, keep the same model and use only
`--microphone --sustained --fixture-window` after its name. Optionally add
`--fast`. This opens the mic once and never retries a missed question by
keyboard. By default macOS speaks the six questions. To supply recorded prompts,
add `--spoken-fixtures` followed by a directory containing `prompt0.wav` through
`prompt5.wav` in the order of `questions` in `LocalLiveBenchmark.swift`. The two
latest runs used locally generated Bella prompts. In a sustained speaker
test the fixture player schedules the WAV on the audio device. The playback
interval starts at the end of the scheduled clip. It excludes sound travel
and hardware output latency. The basic debug build uses
installed speech. For a neural playback benchmark, include the packaged
`Contents/Resources/brain` from the disk image build in the debug bundle
before signing. Check for “neural voice selected” and any fallback in the log.

To isolate recognition and inference from the speakers and microphone, use
`--sustained --replay-fixtures --spoken-fixtures DIR --fast` without `--microphone`.
Use the same six mono 24 kHz WAV files, each up to five seconds long. Replay
feeds 16-bit samples to the recognizer. Check `sustained exact` and each
`conversation_check`. The `mic_match` flag is always false in replay mode.
Add `--extended` for twelve turns with different values in the second half.
Use `--long-replay` for 24 turns across the twelve-exchange memory window.
It requires `prompt0.wav` through `prompt23.wav` with the same six questions
in each group. To generate these files locally with Bella, Fenrir, Sky and
Heart, run `python3 scripts/live_speech_fixtures.py /path/to/VoiceStation.app /tmp/live-prompts`
using a trusted package with the bundled voice and a new output directory.
Use that directory with `--spoken-fixtures`. The generator does not open the mic.

For a separate 12-turn conversation about the practice page, run the same
generator with a new destination and `--practice`. Start the signed debug
benchmark with `--fast --sustained --replay-fixtures --spoken-fixtures DIR`
and `--practice-pages PAGES`. Use the 1024 × 810 renders described below for
PAGES. This alternates four voices across project names, two directions
of a filter change, follow-up readings and recall. It uses no mouse or
keyboard actions.

Use `--room-noise` for a repeatable challenge with two tones and broadband noise.
Combine it with `--long-replay` for a 24-turn noise test. The benchmark logs
`local history reply` when an answer came directly from memory. It applies
the same answer checks to these replies and model replies.
Run again with both `--room-noise` and `--unfiltered-replay` to bypass the spectral
filter while keeping the high-pass filter. Both paths count every missed prompt.
Replay measures the software path. It cannot measure the Mac’s acoustic input.
For a separate room test, choose **Settings → Voice → Input level → Check
microphone** while Local Live is selected and the mic is idle. Stay quiet for
one second, then speak for four seconds. Only the sound levels are measured.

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
