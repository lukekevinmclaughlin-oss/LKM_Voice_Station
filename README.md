# LKM Voice Station

Voice Station is a hands-free voice and screen agent for desktop apps. Say the wake phrase
("Hey Voice Station" by default) and a request, and it plans and carries out the steps on
your screen, in any app, with the model you choose: OpenAI, Anthropic, Google Gemini,
OpenRouter, DeepSeek, or a local model (Ollama, LM Studio, vLLM, any OpenAI-compatible server).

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

Brain only: `make brain-only`, then `.venv/bin/voice-station --help`.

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
     --mode background --capture screen --listen-mode wake_phrase --wake-phrase "Hey Voice Station" \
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
| `wake_phrase` | any short phrase, matched case-insensitively, punctuation ignored | `Hey Voice Station` |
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
