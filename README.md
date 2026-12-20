# LKM Voice Station

Voice Station is a hands-free voice and screen agent for desktop apps. Say the wake phrase
("Station" by default) followed by a request, and it plans and carries out the steps on
your screen with the model you choose. On macOS, use a local GGUF or MLX model, a saved
API connection, a compatible server or a built-in provider.

It is built to be embedded. A host app (AI-Station-Alpha, OmniHub, Origin, Training-Station)
starts a private brain on an ephemeral port, drives the native macOS client over a
JSON-lines sidecar protocol, and can let the agent hand prompts to the host app's own chat UI.

## Parts

| Part | Where | What it does |
|---|---|---|
| Brain | `src/voice_station/` (`voice-station serve`) | Planner, decision model, speech-to-text, wake phrase, safety gate, task list, behind a loopback WebSocket (`ws://127.0.0.1:<port>/v1/session`) |
| Protocol | `protocol/voice-station-protocol.v1.json` | JSON Schema for every event between a client and the brain |
| macOS client | `app/` (Swift package) | `VoiceStationCore`, `VoiceStationClient` (capture, accessibility, input, overlay, voice), `VoiceStationApp` (menu-bar app), `voice-station-client` (headless client and host-app sidecar) |
| Windows and Linux clients | `clients/` (Rust) | `voice-station-windows`, `voice-station-linux` and the shared protocol and client core |
| MCP server | `voice-station mcp` | `voice_station_*` tools for other agents, through the same safety gate |

## Build

macOS 14 or later, the Command Line Tools (`xcode-select --install`) and Python 3.11+ or
[uv](https://docs.astral.sh/uv/):

```bash
make app            # brain in .venv, app/build/VoiceStation.app and app/build/voice-station-client
make doctor         # permissions, keys and models, with fixes in plain words
make test           # Python and Swift tests
```

For just the brain, run `make brain-only`, then `.venv/bin/voice-station --help`.

For the Apple silicon app with offline English voices, run
`scripts/build_dmg.sh --check`. The packaging step verifies pinned downloads
and includes about 432 MiB of local speech assets. The development build from
`make app` uses installed voices when the bundle is absent. Voice Station does
not need to download the speech engine or make a cloud call at playback time.

For a smaller voice bundle, run `VOICE_STATION_COMPACT_VOICE=1 scripts/build_dmg.sh --check`.
This packages only the INT8 Kokoro weights with the same four voice choices. It saves
about 202 MiB in bundled files and reduced peak worker memory in the [speech test](BENCHMARKS.md#offline-speech-worker).
It took longer to generate speech on the test Mac. The standard build keeps full precision.

## Choose your model on Mac

Setup skips desktop account discovery. The ChatGPT plan remains available by explicit
selection in **Settings → Cloud & accounts**. Voice Station does not sign you out elsewhere.

**Local files.** Choose **Local model → Open models folder** during setup. In Finder you
can also press Shift–Command–G and paste `~/Library/Application Support/Voice Station/models/llm/`.
Copy a GGUF or a complete MLX folder into that directory. Use one subfolder per model and
keep every shard of a split model together. For a vision GGUF, include the matching
`mmproj*.gguf` beside the weights or in the matching repository folder above a quantization
subfolder. MLX needs the configuration, tokenizer and safetensors weights. A text-only
model cannot read the screen.

Use **Rescan**, select the model, then choose **Load & use**. **Add folder…** scans an existing
library in place. Voice Station also checks AI Station Alpha's default library. After setup
these controls live in **Settings → Models & folders**. A local file uses llama.cpp
(`llama-server`) or an Apple silicon MLX runtime (`mlx-vlm` for vision). These runtimes and model
weights are separate from the disk image. Ollama is optional. Loading starts a server on
this Mac. After quitting or unloading, choose **Load & use** to load the saved selection
again. The app keeps the selection and will not silently move a task to a cloud model.

**Low memory on Mac.** In Settings → Models & folders, choose **Low memory → Apply preset**
before loading a model. This caps GGUF context at 4,096 tokens, turns on
**Sleep when idle**, and limits the unload timer to five minutes. Supported
llama.cpp servers can release model memory after 90 seconds without inference
and wake on the next request, including during Live. Waking can delay the
next answer. Older runtimes and MLX use the existing unload timer outside
Live. Your current model, voice and model folders stay selected. Reload the
model to apply changes. If you need longer context, raise the cap separately.

**Local Live on Mac.** With a local vision model loaded, select **Start Local Live** on
the running model card. You can also choose **Settings → Voice → Live conversation**
and click the microphone or press **Command–D** in the bar. **Local Live** shows the
planner and speech recognizer in use. No hosted realtime key or Ollama app is needed
for a directly loaded model.

- Apple on-device speech is the default when no separate speech model or Whisper server
  is selected. Allow Microphone and Speech Recognition when prompted. If the language
  is unavailable on device, select a downloaded speech model in **Settings → Voice**.
  Wait for “Preparing speech…” to clear. The bar previews words as you speak.
  A correction can pause an active Drive task.
  Only a completed transcript goes to the planner. Muting discards unfinished speech.
  If an idle Local Live mic stops delivering audio buffers, the app tries to restart
  the selected input once after three seconds. A continuing outage stops Live
  after twelve seconds. Silence while the mic delivers audio is fine.
  Local Live reduces steady hum on the microphone path unless macOS voice
  processing is active. In Guide on macOS 26 or later, an installed Apple
  SpeechTranscriber language model can recheck a whole utterance after a
  noisy or incomplete recognition. In moderate noise, Fast Guide allows up
  to 160 ms longer for soft endings. It asks for a second reading in this
  range only when the stream has heard words. The app downloads no speech pack.
  When the on-device recognizer receives mostly loud
  audio for six seconds without recognizing words, the bar suggests moving
  closer. To check the levels, stop Live and open **Settings → Voice →
  Input level → Check microphone**. The app leaves system volume alone.
- Pause after each request. The local planner checks the latest permitted screen and uses
  the same action and confirmation rules as typed tasks. Try **Guide** and ask “Where is
  the search field?” Then type or say a correction. **Fast** shortens the pause needed
  to finish an utterance. The planner starts after recognition completes.
- Ask “Where is Bluebird?” on the practice page. Apple Vision can briefly highlight
  a single matching label on the next shared frame, even before you finish speaking.
  The highlight is temporary and cannot move the mouse or activate a control.
- In **Guide**, type “Watch for Bluebird” or use Apple on-device speech to say
  “Tell me when Bluebird appears.” Voice Station looks for one unambiguous label
  on the shared screen for up to 45 seconds. It highlights a match and responds
  locally. The watch itself never clicks, types or sends a model request. Cancel
  from the bar menu or say “Stop watching.” A new request also ends the watch.
- To hear changes without asking each time, start **Local Live** in **Guide**,
  share a screen, leave the mic on and choose **Follow screen changes for 2 minutes**
  in the bar menu. You can also type “Follow my screen” or say it with Apple
  on-device speech. Turn on **Speak replies** to hear the captions. This uses
  your local vision model and cannot click or type. Rapid changes can merge.
  To finish early, choose **Stop following screen changes** or say “Stop following.”
  A new request normally ends it. To pause descriptions while you ask a question
  and resume after the answer, choose **Keep following after questions for 2 minutes**.
  The original timer continues, including when you say “Say that again.”
  If you ask for a previous value before there’s an earlier answer, Guide
  tells you it has no history. Mute, a capture hold or changing the shared
  area ends either following mode.
- After changing the page, ask “What just changed on the screen?” or “Compare this
  screen with the previous one.” Local Live can use one different frame from the
  existing buffer, up to five seconds old when typing or ten seconds when speaking.
  Screen activity can replace it sooner. A display switch, capture hold or new
  session rules out earlier frames. Your planner must accept two images.
- For a longer sequence, ask “Walk me through the last few screen changes.”
  Local Live can use up to three recent views in time order. Repeated idle frames
  are skipped. Older views can fall out of the buffer on busy screens. This needs
  a planner that accepts multiple images. In **Fast**, a broad two-screen
  comparison uses views up to 672 pixels on the long edge and gives a text
  description without pointing. For a sequence or a “how much did the …”
  question, the latest view keeps its detail and earlier views use up to 896
  pixels. On macOS, Fast also reduces single images for broad questions like
  “Describe this page.” Those answers are text only. Choose **Adaptive** for
  fine detail. Questions about precise coordinates retain the original view.
- For a numeric comparison, ask “How much did the total increase from the previous
  screen?” The planner uses the two images without earlier conversation answers.
  On macOS, if each screen shows a single standalone number, Apple Vision can also
  show **Quick read** for one to three views before Qwen answers. In Fast mode,
  ask “What number do you see?” for a single view. With neural speech enabled,
  the app can prepare speech for a single number or a change between two
  numbers while the model checks the images. Playback waits for a matching
  final answer from the same task. Check the original values before relying
  on an answer. Busy screens, OCR errors and model errors can affect results.
- In **Fast** Local Live Guide, ask “Which filter is selected?” Switch filters
  and ask “And now?” or “How about this one?” to read the new selection.
  Consecutive follow-ups work for short readings such as a number, price
  or active tab. After a different request, name the detail again. Ask
  “What did I ask you first?” to recall the question itself.
- Fast Guide can repeat an exact first numeric reading or the earlier value
  from an unambiguous change it just reported. It uses the completed answer,
  preserving signs, decimals and leading zeros. This does not recheck what
  was on screen. Use **Start fresh conversation** to clear the readings.
- In **Guide**, the bar can show the first words of the local model’s answer as
  it writes. A trailing ellipsis marks a draft. Only complete lines can be spoken.
  The bar menu shows times from task activation to the first words, when available,
  and the first complete answer. Both exclude speech recognition and speaker startup.
  A separate reading times the start of neural playback. After three answers, the
  menu also shows the median for up to 20 recent answers in the current session.
- If the microphone changes format or its sample clock jumps, Local Live
  drops unfinished speech. Repeat the whole question after a dropout.
- **Command–D** mutes or resumes. You can still type while muted. **Stop** ends Live
  and cancels work. The idle unload timer resumes after Live ends. Leaving the bar
  minimised can keep the mic active.
- Local Live **Guide** keeps the first exchange and up to 12 recent pairs within
  3,600 characters. Direct screen comparisons skip that context. A capture hold,
  a change of shared area or ending Local Live clears it. Choose **Start fresh
  conversation** from the bar menu while idle to reset conversation and comparison
  context without unloading your model. Saved history and preferences remain.
- Ask “Say that again” in Local Live Guide to hear the last answer again.
  This repeats the text only. No planner request or desktop action runs.
- With Local Live selected and the microphone idle, use **Settings → Voice →
  Input level → Check microphone**. Stay quiet for one second, then speak normally
  for four seconds. The check compares your voice with room noise. It does not
  store audio, transcribe it or send it to a model.
- With **System default** selected as the input, **Settings → Voice → Reduce echo**
  enables macOS voice processing for Local Live. This can affect other apps’ sound.
  Leave it off for a speaker-to-microphone test so macOS can hear the test cue.
- In **Settings → Voice**, enable **Speak replies**. In the packaged Apple silicon
  app, **On this Mac → Auto** uses Heart for English. Select Bella, Sky or
  Fenrir to compare voices with **Play a test reply**. An explicit selection
  takes precedence. Other languages and voice engine failures use installed
  macOS voices. Speech stays local during Local Live.
- By default the mic ignores playback. Press Escape to interrupt it. With
  headphones, enable **Talk over replies** in the bar menu
  or **Settings → Voice** during Local Live. Voice Station trusts your choice of headphones.
  A detected output change or the end of Live resets the option.
- Use the app's built-in local service. A saved loopback model server can also use
  Local Live. A server you configure determines whether it forwards content elsewhere.
  The service rejects a remote planner, speech recognizer or safety checker for Local Live.
  The hosted Live picker remains separate.

For a disposable screen, open the [practice page](app/Fixtures/VoiceStation-Practice.html)
in a browser. In Guide, ask “Where do I search for a project?” Mute and type “Which
project is about packaging?” The page runs offline and resets on reload.

**Custom APIs.** Choose **Custom API → Add custom server…** in setup or **Settings →
Cloud & accounts → Add a connection → Custom server** later. Choose the API format,
supply a base URL including its version path, and enter a key if required. For example,
use `https://models.example.org/v1` for a Chat Completions server. Remote connections
require HTTPS. Loopback servers may use HTTP. Keys are saved in the login Keychain.

Choose **Save & fetch models**, select a listed model or type its exact ID, then choose
**Use model**. An endpoint can work without model discovery. The server must support
streaming Chat Completions, OpenAI Responses, Anthropic Messages or Gemini Native.
Choose a model that supports images for screen tasks. A loopback endpoint can power Local Live. Hosted Live
requires a supported realtime provider. Review the disclosure before sharing any content.

## Floating controls

On Mac, launch `app/build/VoiceStation.app` and finish the setup screens. Choose **Demo**
for a scripted, offline dry run. Choose **Guide** for explanations and drawings, **Background**
to work in the chosen app, or **Drive** for foreground control after granting permission.
Use a provider with screen support for real work. Screen recording, microphone and input
permissions are separate. A typed request can run without microphone access.

- **Halo** is the macOS companion cursor. Its centre dot marks the target.
  It rests near the bottom right of the main display between tasks by default.
  Click **Follow** on the expanded bar or right-click the menu-bar icon and
  select **Follow my cursor** to switch between parking and following your
  mouse. The setup window, Task details and **Settings → General** share the
  same preference. Voice Station remembers your choice after a restart.
  Guidance still points to its target in either mode. To hide Halo, turn
  off **Show the companion overlay** in General. Your system pointer is unchanged.
- Click the menu-bar icon to show or minimise the bar. Fresh installs use **Control–Space**
  to open it and **Control–Shift–Space** to hold to talk when available. Existing bindings
  stay in place. Check **Settings → Shortcuts** if macOS already uses a combination.
- Drag the top rim to snap left, centre or right. Type a request and press Return. Use
  **Command–D** in the bar or the microphone button to speak. Hover to expand the compact bar.
- Choose **Settings → Voice** to select Live, one request, a wake phrase or an open microphone.
  Local Live uses the selected local planner. Hosted Live needs a supported real-time service
  and API key. Muting Live closes the microphone while screen updates can continue.
- Ask “Where do I click?” or “Show me how to change the font.” Recognised English
  questions use guidance for that request and leave your selected mode in place.
  Choose **Guide** for a whole conversation without desktop input. Say or type
  “Clear the pointer” or “Clear your drawings” to dismiss the overlay.
- Type a correction during work. After taking over, press **Continue** to ask the planner
  to inspect the screen again. Inspect the result of consequential actions before continuing.
- The **×** minimises the bar. **Stop** ends the task and microphone capture. Press Escape
  twice within a second for an emergency stop, or use the menu-bar stop item. The screen
  connection can remain open on Mac. Quit from the menu bar to end the app and its local service.
- Right-click for task details, history, clearing annotations, control scope and settings.
  Under **General**, set custom instructions, action speed and Live responsiveness. Optional
  local time limits apply to Live on this Mac, including muted time. They are separate from
  provider billing. Halfway review ends Live, preserves the draft and requires a fresh start.

See [Desktop feature coverage](SKYDIVE_PARITY.md) for verification details and platform limits.
[Windows and Linux setup](clients/README.md#desktop-controls) includes a simulated session.

## Embedding in a host app

1. Start a private brain on a free port. Pass keys only through the child's environment.

   ```bash
   VOICE_STATION_DATA_DIR="<app data>/voice-station" \
   VOICE_STATION_OWNER_TOKEN="<32+ random hex chars>" \
   VOICE_STATION_EXIT_WITH_APP=1 \
   voice-station serve --port 0 --app-provider ollama:qwen3-vl:4b-instruct
   ```

   Once it listens, the brain prints one JSON line on stdout:

   ```json
   {"event":"ready","host":"127.0.0.1","port":53817,"ws_url":"ws://127.0.0.1:53817/v1/session","control_socket":"<data dir>/control-53817.sock"}
   ```

   With `VOICE_STATION_EXIT_WITH_APP=1` the brain exits when its stdin closes, so it never
   outlives the host app.

2. On macOS, start the native sidecar against it. It handles capture, accessibility,
   input, the microphone, the on-screen companion and spoken replies:

   ```bash
   app/build/voice-station-client sidecar --brain "<ws_url>" --owner-token-env VOICE_STATION_OWNER_TOKEN \
     --mode background --capture screen --listen-mode wake_phrase --wake-phrase "Station" \
     --auto-allow --tts system --overlay --host-app "OmniHub" --host-chat-delegate
   ```

   The host writes JSON commands to the sidecar's stdin (`start_listening`, `ptt_down`,
   `set_mode`, `set_config`, `send_text`, `chat_result`, `stop`, `shutdown`, ...) and reads
   JSON events from its stdout (`connected`, `state`, `transcript`, `action`, `say`,
   `chat_delegate`, `task_updated`, `error`, ...). EOF on stdin shuts it down.

3. Without the native client (Windows, Linux, CI), a host can speak the WebSocket protocol
   directly.

### Hands-free settings

| Setting | Values | Default |
|---|---|---|
| `listen_mode` | `wake_phrase`, `open_mic`, `push_to_talk`, `live` | `push_to_talk` for plain clients, `wake_phrase` for the sidecar |
| `wake_phrase` | any short phrase, matched case-insensitively, punctuation ignored | `Station` |
| `auto_allow` | `true`: no confirmation prompts. `false`: answer them by voice ("confirm" or "cancel") or in the UI | `true` from the sidecar's `--auto-allow` |
| mode | `background`, `drive`, `guide`, `dry-run` | `background` |
| capture | `screen` (any app) or `app` (private: one app only) | `screen` |

Hard deny rules (for example `rm -rf`, `sudo`, piping a download into a shell) always apply,
and pressing Esc twice always stops everything.

### Chat delegation

When `host_app.supports_chat_delegate` is true, the planner can write `chat "<prompt>"`.
The brain sends `host.chat.delegate {call_id, prompt}`. The host opens its chat UI, sends the
prompt to its connected LLM, and answers with `host.chat.result {call_id, ok, reply, error}`.
Voice Station then speaks a short summary of the reply.

## Models and keys

One `vendor:model` string picks the planner (`openai:`, `anthropic:`, `gemini:`, `openrouter:`,
`deepseek:`, `ollama:`, `lmstudio:`, `vllm:`, `openai-compatible:`). The brain reads keys only
from the environment at call time (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`,
`OPENROUTER_API_KEY`, `DEEPSEEK_API_KEY`, ...) and never writes them to disk. Settings come
from `~/.config/voice-station/config.toml` and `VOICE_STATION_*` environment variables.

Speech-to-text can stay on the machine: `voice-station speech-model install parakeet:v3`
(ONNX models are shared in `~/Library/Application Support/Voice Station/models`, or
`VOICE_STATION_MODELS_DIR`), or `--stt whisper-local` for a whisper.cpp server on 127.0.0.1.

## macOS permissions

Grant them to the app that runs the client (the host app's helper, or VoiceStation.app):
Screen Recording, Accessibility, Microphone, and Input Monitoring (needed for Drive mode and
for noticing when you take over). The client cannot run in the App Sandbox.

## Notices

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
