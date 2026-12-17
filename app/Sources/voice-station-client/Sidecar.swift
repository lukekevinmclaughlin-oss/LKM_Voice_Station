import AppKit
import AVFoundation
import Darwin
import Foundation
import VoiceStationClient
import VoiceStationCore

/// `voice-station-client sidecar`: machine-readable JSON-lines bridge for host apps.
/// Stdin receives JSON-lines commands; stdout emits flushed JSON-lines events and nothing else.
/// All diagnostics and logs go to stderr.
enum Sidecar {
    static let helpText = """
    usage: voice-station-client sidecar [options]

    Run a headless Voice Station client controlled over stdin/stdout JSON-lines.
    Only one JSON object per line is written to stdout (flushed); logs go to stderr.

    options:
      --brain URL                  Brain WebSocket URL (default: \(VoiceStation.defaultBrainURL))
      --owner-token-env NAME       Read owner token from environment variable NAME for HMAC proof
      --mode MODE                  background | drive | guide | dry-run (default: background)
      --capture MODE               screen | app (default: screen)
      --target-app NAME            Target app name, bundle id or pid (required for --capture app)
      --listen-mode MODE           wake_phrase | open_mic | push_to_talk | live (default: wake_phrase)
      --wake-phrase PHRASE         Wake phrase (default: "\(ListenMode.defaultWakePhrase)")
      --auto-allow                 Bypass confirmation blockers for owner sessions
      --tts ENGINE                 system | openai | off (default: system)
      --overlay                    Show the Voice Station companion and drawing overlay
      --host-app NAME              Embedding host app display name
      --host-bundle-id ID          Embedding host app bundle identifier
      --host-chat-delegate         Advertise host.chat.delegate support to the planner
      --fps N                      Max capture FPS (default: 4)
      --no-capture                 Disable screen capture
      -h, --help                   Show this help and exit

    stdin commands (JSON lines):
      {"cmd":"start_listening"}
      {"cmd":"stop_listening"}
      {"cmd":"ptt_down"} / {"cmd":"ptt_up"}
      {"cmd":"set_mode","mode":"background|drive|guide|dry-run"}
      {"cmd":"set_capture","capture":"screen|app","target_app":"<optional>"}
      {"cmd":"set_config","listen_mode":"...","wake_phrase":"...","auto_allow":true,"tts":"system|openai|off"}
      {"cmd":"set_live","enabled":true|false}
      {"cmd":"send_text","text":"..."}
      {"cmd":"confirm_reply","id":"...","approved":true|false}
      {"cmd":"chat_result","call_id":"...","ok":true|false,"reply":"...","error":null}
      {"cmd":"stop"}
      {"cmd":"shutdown"}
    """

    static var runner: Runner?

    static func run(_ args: Args) {
        if args.flags.contains("help") {
            print(helpText)
            exit(0)
        }

        var cfg = SessionConfig()
        if let b = args.options["brain"] {
            let s = b.contains("/v1/") ? b : b.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/session"
            guard let u = URL(string: s) else { fail("bad --brain URL '\(b)'") }
            cfg.brainURL = u
        }
        if let envName = args.options["owner-token-env"], !envName.isEmpty {
            if let token = ProcessInfo.processInfo.environment[envName], !token.isEmpty {
                cfg.ownerToken = token
            }
        }
        cfg.mode = args.mode(default: .background)
        cfg.driveConsent = (cfg.mode == .drive)
        cfg.targetApp = args.app
        guard let capture = CaptureMode.resolve(args.options["capture"], targetApp: args.app) else {
            fail("unknown --capture '\(args.options["capture"] ?? "")' (screen|app)")
        }
        if capture == .app && args.app == nil { fail("--capture app needs --target-app NAME") }
        cfg.captureMode = capture
        if let fpsRaw = args.options["fps"], let fps = Double(fpsRaw), fps > 0 {
            cfg.capture.maxFPS = fps
        }
        cfg.captureEnabled = !args.flags.contains("no-capture")

        let listenModeRaw = args.options["listen-mode"] ?? ListenMode.wakePhrase.rawValue
        guard let listenMode = ListenMode(rawValue: listenModeRaw) else {
            fail("unknown --listen-mode '\(listenModeRaw)' (wake_phrase|open_mic|push_to_talk|live)")
        }
        cfg.listenMode = listenMode
        cfg.wakePhrase = args.options["wake-phrase"] ?? ListenMode.defaultWakePhrase

        let autoAllow = args.boolFlag("auto-allow") ?? false
        cfg.autoAllow = autoAllow
        cfg.confirmations = !autoAllow

        let ttsRaw = args.options["tts"] ?? SidecarTTS.system.rawValue
        guard let tts = SidecarTTS(rawValue: ttsRaw) else {
            fail("unknown --tts '\(ttsRaw)' (system|openai|off)")
        }
        cfg.speech = speechSettings(for: tts)
        cfg.speechKey = { ProcessInfo.processInfo.environment["OPENAI_API_KEY"] }
        cfg.speakLive = (tts != .off)

        let hostChatDelegate = args.boolFlag("host-chat-delegate") ?? false
        if let hostName = args.options["host-app"], !hostName.isEmpty {
            cfg.hostApp = HostAppInfo(
                name: hostName,
                bundleID: args.options["host-bundle-id"],
                supportsChatDelegate: hostChatDelegate
            )
        } else if hostChatDelegate {
            cfg.hostApp = HostAppInfo(
                name: "Host",
                bundleID: args.options["host-bundle-id"],
                supportsChatDelegate: true
            )
        }

        cfg.sendsMicrophone = true
        cfg.allowSelfTarget = true
        let useOverlay = args.boolFlag("overlay") ?? false
        cfg.flyToTargets = useOverlay

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        var overlay: OverlayController?
        if useOverlay {
            let o = OverlayController()
            o.show()
            overlay = o
        }

        let r = Runner(config: cfg, tts: tts, overlay: overlay)
        runner = r
        r.start()
        app.run()
    }

    static func speechSettings(for tts: SidecarTTS) -> SpeechSettings? {
        switch tts {
        case .off: return nil
        case .system: return SpeechSettings(enabled: true, engine: .system)
        case .openai: return SpeechSettings(enabled: true, engine: .openai)
        }
    }

    static func microphoneStatusString(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not_determined"
        @unknown default: return "unknown"
        }
    }

    final class Runner {
        private var config: SessionConfig
        private var tts: SidecarTTS
        private var overlay: OverlayController?
        private var session: ClientSession?
        private var listeningEnabled = true
        private var previousNonLiveMode: ListenMode
        private var reconnecting = false
        private var shuttingDown = false
        private let stdoutLock = NSLock()
        private let stderrLock = NSLock()

        init(config: SessionConfig, tts: SidecarTTS, overlay: OverlayController?) {
            self.config = config
            self.tts = tts
            self.overlay = overlay
            let initial = config.listenMode ?? .wakePhrase
            self.previousNonLiveMode = initial == .live ? .wakePhrase : initial
        }

        func start() {
            emitPermissions()
            startStdinReader()
            connectSession()
        }

        private func emit(_ event: SidecarEvent) {
            guard let line = try? event.encodedLine() else { return }
            stdoutLock.lock()
            fputs(line + "\n", stdout)
            fflush(stdout)
            stdoutLock.unlock()
        }

        private func log(_ message: String) {
            stderrLock.lock()
            fputs("[voice-station-sidecar] " + message + "\n", stderr)
            fflush(stderr)
            stderrLock.unlock()
        }

        private func emitPermissions() {
            let mic = Sidecar.microphoneStatusString(AVCaptureDevice.authorizationStatus(for: .audio))
            emit(.permissions(
                microphone: mic,
                screenRecording: CGPreflightScreenCaptureAccess(),
                accessibility: AXPermission.trusted,
                inputMonitoring: CGPreflightListenEventAccess()
            ))
        }

        private func connectSession() {
            let s = ClientSession(config: config, overlay: overlay)
            if !listeningEnabled { s.stopContinuousListening() }
            s.events.log = { [weak self] m in self?.log(m) }
            s.events.connected = { [weak self, weak s] c in
                guard let self, let s, self.session === s else { return }
                let mode = self.config.mode.rawValue
                let listenMode = (s.listenMode ?? .pushToTalk).rawValue
                let wakePhrase = s.wakePhrase ?? ListenMode.defaultWakePhrase
                self.emit(.connected(session: c.session, mode: mode, listenMode: listenMode, wakePhrase: wakePhrase))
                if s.listenMode == .live && self.listeningEnabled {
                    s.startLive()
                }
            }
            s.events.disconnected = { [weak self, weak s] why in
                guard let self, let s, self.session === s else { return }
                guard !self.shuttingDown, !self.reconnecting else { return }
                self.log("disconnected: \(why)")
                self.emit(.error(code: "disconnected", message: why))
                self.emit(.state(status: .error, detail: why))
                self.shutdown(exitCode: why.contains("1000") ? 0 : 3)
            }
            s.events.label = { [weak self, weak s] l in
                guard let self, let s, self.session === s else { return }
                let micActive = s.continuousMicActive || s.pttActive || s.live != nil
                self.emit(.from(label: l, microphoneActive: micActive))
            }
            s.events.voiceTranscript = { [weak self, weak s] t in
                guard let self, let s, self.session === s else { return }
                self.emit(.from(transcript: t))
            }
            s.events.voiceWake = { [weak self, weak s] w in
                guard let self, let s, self.session === s else { return }
                self.emit(.from(wake: w))
            }
            s.events.liveTranscript = { [weak self, weak s] t in
                guard let self, let s, self.session === s else { return }
                if t.role == "user" {
                    self.emit(.transcript(final: t.final ?? true, text: t.text, woke: true))
                } else if t.final == true {
                    self.emit(.say(text: t.text))
                }
            }
            s.events.liveState = { [weak self, weak s] l in
                guard let self, let s, self.session === s else { return }
                if let err = l.error, !err.isEmpty {
                    self.emit(.error(code: "live", message: err))
                } else {
                    self.emit(.state(status: l.on ? .listening : .idle, detail: l.provider ?? ""))
                }
            }
            s.events.commandDone = { [weak self, weak s] cmd, out in
                guard let self, let s, self.session === s else { return }
                self.emit(.action(line: cmd.line, ok: out.ok, via: out.via, error: out.error))
            }
            s.events.say = { [weak self, weak s] text in
                guard let self, let s, self.session === s else { return }
                self.emit(.say(text: text))
            }
            s.events.confirmRequest = { [weak self, weak s] req in
                guard let self, let s, self.session === s else { return }
                self.emit(.from(confirmRequest: req))
            }
            s.events.chatDelegate = { [weak self, weak s] d in
                guard let self, let s, self.session === s else { return }
                self.emit(.from(chatDelegate: d))
            }
            s.events.task = { [weak self, weak s] t in
                guard let self, let s, self.session === s else { return }
                self.emit(.from(taskUpdated: t))
            }
            s.events.error = { [weak self, weak s] e in
                guard let self, let s, self.session === s else { return }
                self.emit(.from(error: e))
            }
            session = s
            s.start()
        }

        private func reconnect() {
            reconnecting = true
            let old = session
            session = nil
            old?.close()
            reconnecting = false
            connectSession()
        }

        private func startStdinReader() {
            let thread = Thread { [weak self] in
                var buffer = Data()
                var chunk = [UInt8](repeating: 0, count: 4096)
                while true {
                    let n = Darwin.read(STDIN_FILENO, &chunk, chunk.count)
                    if n > 0 {
                        buffer.append(contentsOf: chunk[0..<n])
                        while let nl = buffer.firstIndex(of: 0x0A) {
                            let raw = buffer[buffer.startIndex..<nl]
                            buffer.removeSubrange(buffer.startIndex...nl)
                            self?.processStdinLine(Data(raw))
                        }
                    } else if n == 0 {
                        if !buffer.isEmpty {
                            self?.processStdinLine(buffer)
                            buffer.removeAll()
                        }
                        DispatchQueue.main.async { self?.shutdown(exitCode: 0) }
                        return
                    } else {
                        if errno == EINTR { continue }
                        DispatchQueue.main.async { self?.shutdown(exitCode: 0) }
                        return
                    }
                }
            }
            thread.name = "voice-station-sidecar-stdin"
            thread.start()
        }

        private func processStdinLine(_ data: Data) {
            guard var line = String(data: data, encoding: .utf8) else {
                emit(.error(code: "bad_command", message: "invalid UTF-8 on stdin"))
                return
            }
            if line.hasSuffix("\r") { line.removeLast() }
            guard !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            do {
                let cmd = try SidecarCommand.parse(line)
                DispatchQueue.main.async { [weak self] in self?.handle(cmd) }
            } catch {
                emit(.error(code: "bad_command", message: error.localizedDescription))
            }
        }

        func handle(_ cmd: SidecarCommand) {
            guard !shuttingDown else { return }
            switch cmd {
            case .startListening:
                listeningEnabled = true
                guard let s = session else { return }
                if s.listenMode == .pushToTalk {
                    if s.beginPushToTalk() { emit(.state(status: .listening, detail: "push_to_talk")) }
                } else if s.listenMode == .live {
                    _ = s.startContinuousListening()
                    if s.live == nil { s.startLive() }
                    emit(.state(status: .listening, detail: "live"))
                } else {
                    if s.listenMode == nil {
                        config.listenMode = .wakePhrase
                        s.sendSessionConfig(listenMode: .wakePhrase)
                    }
                    if s.startContinuousListening() {
                        emit(.state(status: .listening, detail: ""))
                    }
                }
            case .stopListening:
                listeningEnabled = false
                guard let s = session else { return }
                if s.pttActive { s.endPushToTalk() }
                s.stopContinuousListening()
                if s.live != nil { s.stopLive() }
                emit(.state(status: .idle, detail: ""))
            case .pttDown:
                guard let s = session else { return }
                if s.beginPushToTalk() {
                    emit(.state(status: .listening, detail: "push_to_talk"))
                }
            case .pttUp:
                guard let s = session else { return }
                if s.pttActive {
                    s.endPushToTalk()
                    emit(.state(status: .thinking, detail: ""))
                }
            case .setMode(let mode):
                guard config.mode != mode else { return }
                config.mode = mode
                config.driveConsent = (mode == .drive)
                reconnect()
            case .setCapture(let capture, let targetApp):
                if capture == .app && (targetApp == nil || targetApp?.isEmpty == true) {
                    emit(.error(code: "bad_command", message: "set_capture with capture=app requires target_app"))
                    return
                }
                guard config.captureMode != capture || config.targetApp != targetApp else { return }
                config.captureMode = capture
                config.targetApp = targetApp
                reconnect()
            case .setConfig(let patch):
                if let mode = patch.listenMode {
                    config.listenMode = mode
                    if mode != .live { previousNonLiveMode = mode }
                }
                if let phrase = patch.wakePhrase { config.wakePhrase = phrase }
                if let autoAllow = patch.autoAllow {
                    config.autoAllow = autoAllow
                    config.confirmations = !autoAllow
                }
                if let newTTS = patch.tts {
                    tts = newTTS
                    let settings = Sidecar.speechSettings(for: newTTS)
                    config.speech = settings
                    config.speakLive = (newTTS != .off)
                    session?.setSpeech(settings, key: config.speechKey)
                    session?.speakLive = config.speakLive
                }
                if let s = session {
                    if patch.listenMode != nil || patch.wakePhrase != nil || patch.autoAllow != nil {
                        let wasLive = s.live != nil
                        s.sendSessionConfig(
                            listenMode: patch.listenMode,
                            wakePhrase: patch.wakePhrase,
                            autoAllow: patch.autoAllow
                        )
                        if patch.listenMode == .live && !wasLive && listeningEnabled {
                            s.startLive()
                        } else if let m = patch.listenMode, m != .live, wasLive {
                            s.stopLive()
                        }
                    }
                }
            case .setLive(let enabled, let provider):
                guard let s = session else { return }
                if enabled {
                    if let cur = s.listenMode, cur != .live { previousNonLiveMode = cur }
                    config.listenMode = .live
                    config.speakLive = (tts != .off)
                    s.speakLive = config.speakLive
                    s.sendSessionConfig(listenMode: .live)
                    listeningEnabled = true
                    _ = s.startContinuousListening()
                    s.startLive(provider: provider)
                } else {
                    s.stopLive()
                    if s.listenMode == .live {
                        let restore = previousNonLiveMode
                        config.listenMode = restore
                        s.sendSessionConfig(listenMode: restore)
                    }
                }
            case .sendText(let text):
                session?.sendText(text)
            case .confirmReply(let id, let approved):
                session?.sendConfirmReply(id: id, approved: approved)
            case .chatResult(let result):
                session?.sendChatResult(result)
            case .stop:
                session?.userStop()
                emit(.state(status: .paused, detail: "Stopped"))
            case .shutdown:
                shutdown(exitCode: 0)
            }
        }

        func shutdown(exitCode: Int32) {
            guard !shuttingDown else { return }
            shuttingDown = true
            let s = session
            session = nil
            s?.close()
            overlay?.hide()
            fflush(stdout)
            fflush(stderr)
            exit(exitCode)
        }
    }
}
