import Foundation

/// Spoken reply engine choice for `voice-station-client sidecar --tts` and `set_config`.
public enum SidecarTTS: String, Codable, CaseIterable, Sendable {
    case system
    case openai
    case off
}

/// High-level state values emitted on `{"event":"state","status":"...","detail":"..."}`.
public enum SidecarStatus: String, Codable, CaseIterable, Sendable {
    case idle
    case listening
    case woke
    case thinking
    case working
    case paused
    case error
    case done
}

/// Live configuration patch sent via `{"cmd":"set_config", ...}`.
public struct SidecarConfigPatch: Equatable, Sendable {
    public var listenMode: ListenMode?
    public var wakePhrase: String?
    public var autoAllow: Bool?
    public var tts: SidecarTTS?

    public init(listenMode: ListenMode? = nil, wakePhrase: String? = nil,
                autoAllow: Bool? = nil, tts: SidecarTTS? = nil) {
        self.listenMode = listenMode
        self.wakePhrase = wakePhrase
        self.autoAllow = autoAllow
        self.tts = tts
    }

    public var isEmpty: Bool {
        listenMode == nil && wakePhrase == nil && autoAllow == nil && tts == nil
    }
}

/// Parse errors for stdin JSON-lines commands sent to `voice-station-client sidecar`.
public enum SidecarParseError: Error, Equatable, Sendable, LocalizedError {
    case invalidJSON(String)
    case missingField(String)
    case invalidField(name: String, value: String)
    case unknownCommand(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJSON(let why): return "invalid JSON: \(why)"
        case .missingField(let field): return "missing required field '\(field)'"
        case .invalidField(let name, let value): return "invalid value '\(value)' for '\(name)'"
        case .unknownCommand(let cmd): return "unknown command '\(cmd)'"
        }
    }
}

/// Commands read from stdin (one JSON object per line) by `voice-station-client sidecar`.
public enum SidecarCommand: Equatable, Sendable {
    case startListening
    case stopListening
    case pttDown
    case pttUp
    case setMode(InputMode)
    case setCapture(capture: CaptureMode, targetApp: String?)
    case setConfig(SidecarConfigPatch)
    case setLive(enabled: Bool, provider: String?)
    case sendText(String)
    case confirmReply(id: String, approved: Bool)
    case chatResult(HostChatResult)
    case stop
    case shutdown

    /// Parse one JSON line into a typed sidecar command.
    public static func parse(_ line: String) throws -> SidecarCommand {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SidecarParseError.invalidJSON("empty line") }
        let value: JSONValue
        do {
            value = try JSONDecoder().decode(JSONValue.self, from: Data(trimmed.utf8))
        } catch {
            throw SidecarParseError.invalidJSON(error.localizedDescription)
        }
        guard case .object(let obj) = value else {
            throw SidecarParseError.invalidJSON("expected JSON object")
        }
        guard let cmd = obj["cmd"]?.string, !cmd.isEmpty else {
            throw SidecarParseError.missingField("cmd")
        }
        switch cmd {
        case "start_listening":
            return .startListening
        case "stop_listening":
            return .stopListening
        case "ptt_down":
            return .pttDown
        case "ptt_up":
            return .pttUp
        case "set_mode":
            guard let raw = obj["mode"]?.string else { throw SidecarParseError.missingField("mode") }
            guard let mode = InputMode(rawValue: raw) else {
                throw SidecarParseError.invalidField(name: "mode", value: raw)
            }
            return .setMode(mode)
        case "set_capture":
            guard let raw = obj["capture"]?.string else { throw SidecarParseError.missingField("capture") }
            guard let capture = CaptureMode(rawValue: raw) else {
                throw SidecarParseError.invalidField(name: "capture", value: raw)
            }
            let targetApp: String?
            if let t = obj["target_app"] {
                switch t {
                case .null: targetApp = nil
                case .string(let s): targetApp = s.isEmpty ? nil : s
                default: throw SidecarParseError.invalidField(name: "target_app", value: "\(t)")
                }
            } else {
                targetApp = nil
            }
            return .setCapture(capture: capture, targetApp: targetApp)
        case "set_config":
            var patch = SidecarConfigPatch()
            if let v = obj["listen_mode"], v != .null {
                guard let raw = v.string, let mode = ListenMode(rawValue: raw) else {
                    throw SidecarParseError.invalidField(name: "listen_mode", value: v.string ?? "\(v)")
                }
                patch.listenMode = mode
            }
            if let v = obj["wake_phrase"], v != .null {
                guard let s = v.string, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw SidecarParseError.invalidField(name: "wake_phrase", value: v.string ?? "\(v)")
                }
                patch.wakePhrase = s
            }
            if let v = obj["auto_allow"], v != .null {
                guard let b = v.bool else {
                    throw SidecarParseError.invalidField(name: "auto_allow", value: "\(v)")
                }
                patch.autoAllow = b
            }
            if let v = obj["tts"], v != .null {
                guard let raw = v.string, let tts = SidecarTTS(rawValue: raw) else {
                    throw SidecarParseError.invalidField(name: "tts", value: v.string ?? "\(v)")
                }
                patch.tts = tts
            }
            return .setConfig(patch)
        case "set_live":
            guard let enabled = obj["enabled"]?.bool else { throw SidecarParseError.missingField("enabled") }
            let provider: String?
            if let p = obj["provider"], p != .null {
                guard let s = p.string else { throw SidecarParseError.invalidField(name: "provider", value: "\(p)") }
                provider = s.isEmpty ? nil : s
            } else {
                provider = nil
            }
            return .setLive(enabled: enabled, provider: provider)
        case "send_text":
            guard let text = obj["text"]?.string else { throw SidecarParseError.missingField("text") }
            return .sendText(text)
        case "confirm_reply":
            guard let id = obj["id"]?.string, !id.isEmpty else { throw SidecarParseError.missingField("id") }
            guard let approved = obj["approved"]?.bool else { throw SidecarParseError.missingField("approved") }
            return .confirmReply(id: id, approved: approved)
        case "chat_result":
            guard let callID = obj["call_id"]?.string, !callID.isEmpty else {
                throw SidecarParseError.missingField("call_id")
            }
            guard let ok = obj["ok"]?.bool else { throw SidecarParseError.missingField("ok") }
            let reply: String?
            if let r = obj["reply"], r != .null {
                guard let s = r.string else { throw SidecarParseError.invalidField(name: "reply", value: "\(r)") }
                reply = s
            } else {
                reply = nil
            }
            let errorText: String?
            if let e = obj["error"], e != .null {
                guard let s = e.string else { throw SidecarParseError.invalidField(name: "error", value: "\(e)") }
                errorText = s
            } else {
                errorText = nil
            }
            return .chatResult(HostChatResult(callID: callID, ok: ok, reply: reply, error: errorText))
        case "stop":
            return .stop
        case "shutdown":
            return .shutdown
        default:
            throw SidecarParseError.unknownCommand(cmd)
        }
    }
}

/// Events emitted on stdout (one flushed JSON object per line) by `voice-station-client sidecar`.
public enum SidecarEvent: Equatable, Sendable {
    case connected(session: String, mode: String, listenMode: String, wakePhrase: String)
    case permissions(microphone: String, screenRecording: Bool, accessibility: Bool, inputMonitoring: Bool)
    case state(status: SidecarStatus, detail: String = "")
    case transcript(final: Bool, text: String, woke: Bool)
    case action(line: String, ok: Bool, via: String, error: String? = nil)
    case say(text: String)
    case confirmRequest(id: String, action: String, reason: String)
    case chatDelegate(callID: String, prompt: String)
    case taskUpdated(id: String, status: String, summary: String)
    case error(code: String, message: String)

    /// Convert to a `JSONValue` dictionary matching the frozen sidecar wire contract.
    public var jsonValue: JSONValue {
        switch self {
        case .connected(let session, let mode, let listenMode, let wakePhrase):
            return .object([
                "event": .string("connected"),
                "session": .string(session),
                "mode": .string(mode),
                "listen_mode": .string(listenMode),
                "wake_phrase": .string(wakePhrase),
            ])
        case .permissions(let mic, let screenRecording, let accessibility, let inputMonitoring):
            return .object([
                "event": .string("permissions"),
                "microphone": .string(mic),
                "screen_recording": .bool(screenRecording),
                "accessibility": .bool(accessibility),
                "input_monitoring": .bool(inputMonitoring),
            ])
        case .state(let status, let detail):
            return .object([
                "event": .string("state"),
                "status": .string(status.rawValue),
                "detail": .string(detail),
            ])
        case .transcript(let final, let text, let woke):
            return .object([
                "event": .string("transcript"),
                "final": .bool(final),
                "text": .string(text),
                "woke": .bool(woke),
            ])
        case .action(let line, let ok, let via, let error):
            var o: [String: JSONValue] = [
                "event": .string("action"),
                "line": .string(line),
                "ok": .bool(ok),
                "via": .string(via),
            ]
            if let error, !error.isEmpty { o["error"] = .string(error) }
            return .object(o)
        case .say(let text):
            return .object([
                "event": .string("say"),
                "text": .string(text),
            ])
        case .confirmRequest(let id, let action, let reason):
            return .object([
                "event": .string("confirm_request"),
                "id": .string(id),
                "action": .string(action),
                "reason": .string(reason),
            ])
        case .chatDelegate(let callID, let prompt):
            return .object([
                "event": .string("chat_delegate"),
                "call_id": .string(callID),
                "prompt": .string(prompt),
            ])
        case .taskUpdated(let id, let status, let summary):
            return .object([
                "event": .string("task_updated"),
                "id": .string(id),
                "status": .string(status),
                "summary": .string(summary),
            ])
        case .error(let code, let message):
            return .object([
                "event": .string("error"),
                "code": .string(code),
                "message": .string(message),
            ])
        }
    }

    /// Encode as a single JSON line (no trailing newline, no embedded raw newlines).
    public func encodedLine() throws -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try enc.encode(jsonValue), as: UTF8.self)
    }

    // MARK: - Brain event mapping

    /// Map a brain `computer.label.updated` event to a sidecar `state` event.
    public static func from(label: LabelUpdated, microphoneActive: Bool) -> SidecarEvent {
        let status: SidecarStatus
        let detail: String
        switch label.label {
        case AgentLabel.listening.rawValue:
            status = microphoneActive ? .listening : .idle
            detail = label.detail ?? ""
        case AgentLabel.thinking.rawValue:
            status = .thinking
            detail = label.detail ?? ""
        case AgentLabel.working.rawValue:
            status = .working
            detail = label.detail ?? ""
        case AgentLabel.paused.rawValue:
            status = .paused
            detail = label.detail ?? ""
        case AgentLabel.waiting.rawValue:
            status = .paused
            detail = label.detail ?? label.label
        case AgentLabel.idle.rawValue:
            status = .idle
            detail = label.detail ?? ""
        default:
            switch label.label.lowercased() {
            case "woke": status = .woke
            case "done": status = .done
            case "error": status = .error
            case "idle": status = .idle
            case "listening": status = microphoneActive ? .listening : .idle
            case "thinking": status = .thinking
            case "paused": status = .paused
            default: status = .working
            }
            detail = label.detail ?? ""
        }
        return .state(status: status, detail: detail)
    }

    /// Map a brain `voice.transcript` event to a sidecar `transcript` event.
    public static func from(transcript: VoiceTranscript) -> SidecarEvent {
        .transcript(final: transcript.final, text: transcript.text, woke: transcript.woke ?? false)
    }

    /// Map a brain `voice.wake` event to a sidecar `state` (`woke`) event.
    public static func from(wake: VoiceWake) -> SidecarEvent {
        .state(status: .woke, detail: wake.text.isEmpty ? wake.phrase : wake.text)
    }

    /// Map a brain `confirm.request` event to a sidecar `confirm_request` event.
    public static func from(confirmRequest r: ConfirmRequest) -> SidecarEvent {
        let reason = r.countdown_s.isFinite && r.countdown_s > 0
            ? "Requires confirmation (\(Int(max(1, r.countdown_s.rounded())))s)"
            : "Requires confirmation"
        return .confirmRequest(id: r.confirm_id, action: r.summary, reason: reason)
    }

    /// Map a brain `host.chat.delegate` event to a sidecar `chat_delegate` event.
    public static func from(chatDelegate d: HostChatDelegate) -> SidecarEvent {
        .chatDelegate(callID: d.call_id, prompt: d.prompt)
    }

    /// Map a brain `task.updated` event to a sidecar `task_updated` event.
    public static func from(taskUpdated t: TaskUpdated) -> SidecarEvent {
        let summary = t.title.isEmpty ? (t.notes?.joined(separator: "; ") ?? "") : t.title
        return .taskUpdated(id: t.task_id, status: t.state, summary: summary)
    }

    /// Map a brain `error` event to a sidecar `error` event.
    public static func from(error e: ErrorEvent) -> SidecarEvent {
        .error(code: e.code, message: e.message)
    }
}
