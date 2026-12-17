import Foundation
import Testing
@testable import VoiceStationCore

@Suite struct SidecarProtocolTests {

    @Test func newProtocolTypesRoundTrip() throws {
        let host = HostAppInfo(name: "OmniHub", bundleID: "com.example.omnihub", supportsChatDelegate: true)
        let create = SessionCreate(
            displays: [DisplayInfo(id: 1, widthPt: 1440, heightPt: 900, scale: 2, originX: 0, originY: 0)],
            mode: .background, inputBackend: "ax+pid", targetApp: nil, capture: .screen, confirmations: false,
            listenMode: .wakePhrase, wakePhrase: "Hey Voice Station", autoAllow: true, hostApp: host
        )
        let createData = try JSONEncoder().encode(create)
        let decodedCreate = try JSONDecoder().decode(SessionCreate.self, from: createData)
        #expect(decodedCreate == create)
        #expect(decodedCreate.listen_mode == "wake_phrase")
        #expect(decodedCreate.wake_phrase == "Hey Voice Station")
        #expect(decodedCreate.auto_allow == true)
        #expect(decodedCreate.host_app == host)

        let cfg = SessionConfigUpdate(listenMode: .openMic, wakePhrase: "Hey Omni", autoAllow: false, hostApp: host)
        #expect(!cfg.isEmpty)
        #expect(SessionConfigUpdate().isEmpty)
        let decodedCfg = try JSONDecoder().decode(SessionConfigUpdate.self, from: try JSONEncoder().encode(cfg))
        #expect(decodedCfg == cfg)

        let chatRes = HostChatResult(callID: "chat_1", ok: true, reply: "All tests pass.", error: nil)
        let decodedRes = try JSONDecoder().decode(HostChatResult.self, from: try JSONEncoder().encode(chatRes))
        #expect(decodedRes == chatRes)

        let del = HostChatDelegate(callID: "chat_9", prompt: "Summarize PR #42")
        let decodedDel = try JSONDecoder().decode(HostChatDelegate.self, from: try JSONEncoder().encode(del))
        #expect(decodedDel == del)

        let wake = VoiceWake(phrase: "Hey Voice Station", text: "open Safari")
        let decodedWake = try JSONDecoder().decode(VoiceWake.self, from: try JSONEncoder().encode(wake))
        #expect(decodedWake == wake)

        let tr = VoiceTranscript(text: "hey voice station open safari", final: true, woke: true)
        let decodedTr = try JSONDecoder().decode(VoiceTranscript.self, from: try JSONEncoder().encode(tr))
        #expect(decodedTr == tr)

        #expect(ListenMode.wakePhrase.streamsContinuously)
        #expect(ListenMode.openMic.streamsContinuously)
        #expect(!ListenMode.pushToTalk.streamsContinuously)
        #expect(!ListenMode.live.streamsContinuously)
    }

    @Test func parseAllSidecarCommands() throws {
        #expect(try SidecarCommand.parse(#"{"cmd":"start_listening"}"#) == .startListening)
        #expect(try SidecarCommand.parse(#"{"cmd":"stop_listening"}"#) == .stopListening)
        #expect(try SidecarCommand.parse(#"{"cmd":"ptt_down"}"#) == .pttDown)
        #expect(try SidecarCommand.parse(#"{"cmd":"ptt_up"}"#) == .pttUp)
        #expect(try SidecarCommand.parse(#"{"cmd":"set_mode","mode":"background"}"#) == .setMode(.background))
        #expect(try SidecarCommand.parse(#"{"cmd":"set_mode","mode":"drive"}"#) == .setMode(.drive))
        #expect(try SidecarCommand.parse(#"{"cmd":"set_mode","mode":"guide"}"#) == .setMode(.guide))
        #expect(try SidecarCommand.parse(#"{"cmd":"set_mode","mode":"dry-run"}"#) == .setMode(.dryRun))

        #expect(try SidecarCommand.parse(#"{"cmd":"set_capture","capture":"screen"}"#)
            == .setCapture(capture: .screen, targetApp: nil))
        #expect(try SidecarCommand.parse(#"{"cmd":"set_capture","capture":"screen","target_app":null}"#)
            == .setCapture(capture: .screen, targetApp: nil))
        #expect(try SidecarCommand.parse(#"{"cmd":"set_capture","capture":"screen","target_app":""}"#)
            == .setCapture(capture: .screen, targetApp: nil))
        #expect(try SidecarCommand.parse(#"{"cmd":"set_capture","capture":"app","target_app":"Safari"}"#)
            == .setCapture(capture: .app, targetApp: "Safari"))

        #expect(try SidecarCommand.parse(
            #"{"cmd":"set_config","listen_mode":"open_mic","wake_phrase":"Hey Alpha","auto_allow":true,"tts":"openai"}"#
        ) == .setConfig(SidecarConfigPatch(listenMode: .openMic, wakePhrase: "Hey Alpha", autoAllow: true, tts: .openai)))

        #expect(try SidecarCommand.parse(#"{"cmd":"set_config","tts":"off"}"#)
            == .setConfig(SidecarConfigPatch(tts: .off)))

        #expect(try SidecarCommand.parse(#"{"cmd":"set_live","enabled":true}"#) == .setLive(enabled: true, provider: nil))
        #expect(try SidecarCommand.parse(#"{"cmd":"set_live","enabled":false}"#) == .setLive(enabled: false, provider: nil))
        #expect(try SidecarCommand.parse(#"{"cmd":"send_text","text":"open Notes"}"#) == .sendText("open Notes"))
        #expect(try SidecarCommand.parse(#"{"cmd":"confirm_reply","id":"c_1","approved":true}"#)
            == .confirmReply(id: "c_1", approved: true))
        #expect(try SidecarCommand.parse(#"{"cmd":"confirm_reply","id":"c_2","approved":false}"#)
            == .confirmReply(id: "c_2", approved: false))

        #expect(try SidecarCommand.parse(
            #"{"cmd":"chat_result","call_id":"call_1","ok":true,"reply":"Done","error":null}"#
        ) == .chatResult(HostChatResult(callID: "call_1", ok: true, reply: "Done", error: nil)))
        #expect(try SidecarCommand.parse(
            #"{"cmd":"chat_result","call_id":"call_2","ok":false,"reply":null,"error":"offline"}"#
        ) == .chatResult(HostChatResult(callID: "call_2", ok: false, reply: nil, error: "offline")))

        #expect(try SidecarCommand.parse(#"{"cmd":"stop"}"#) == .stop)
        #expect(try SidecarCommand.parse(#"{"cmd":"shutdown"}"#) == .shutdown)
    }

    @Test func parseCommandErrors() {
        #expect(throws: SidecarParseError.self) { _ = try SidecarCommand.parse("not json") }
        #expect(throws: SidecarParseError.missingField("cmd")) { _ = try SidecarCommand.parse("{}") }
        #expect(throws: SidecarParseError.unknownCommand("explode")) {
            _ = try SidecarCommand.parse(#"{"cmd":"explode"}"#)
        }
        #expect(throws: SidecarParseError.invalidField(name: "mode", value: "turbo")) {
            _ = try SidecarCommand.parse(#"{"cmd":"set_mode","mode":"turbo"}"#)
        }
        #expect(throws: SidecarParseError.invalidField(name: "listen_mode", value: "telepathy")) {
            _ = try SidecarCommand.parse(#"{"cmd":"set_config","listen_mode":"telepathy"}"#)
        }
        #expect(throws: SidecarParseError.invalidField(name: "tts", value: "robot")) {
            _ = try SidecarCommand.parse(#"{"cmd":"set_config","tts":"robot"}"#)
        }
        #expect(throws: SidecarParseError.missingField("approved")) {
            _ = try SidecarCommand.parse(#"{"cmd":"confirm_reply","id":"c_1"}"#)
        }
        #expect(throws: SidecarParseError.missingField("call_id")) {
            _ = try SidecarCommand.parse(#"{"cmd":"chat_result","ok":true}"#)
        }
    }

    @Test func encodeSidecarEventsAsSingleLineJSON() throws {
        func decode(_ ev: SidecarEvent) throws -> [String: Any] {
            let line = try ev.encodedLine()
            #expect(!line.contains("\n"))
            #expect(!line.contains("\r"))
            return try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }

        let conn = try decode(.connected(session: "s_1", mode: "background", listenMode: "wake_phrase", wakePhrase: "Hey Voice Station"))
        #expect(conn["event"] as? String == "connected")
        #expect(conn["session"] as? String == "s_1")
        #expect(conn["mode"] as? String == "background")
        #expect(conn["listen_mode"] as? String == "wake_phrase")
        #expect(conn["wake_phrase"] as? String == "Hey Voice Station")

        let perms = try decode(.permissions(microphone: "authorized", screenRecording: true, accessibility: true, inputMonitoring: false))
        #expect(perms["event"] as? String == "permissions")
        #expect(perms["microphone"] as? String == "authorized")
        #expect(perms["screen_recording"] as? Bool == true)
        #expect(perms["accessibility"] as? Bool == true)
        #expect(perms["input_monitoring"] as? Bool == false)

        let st = try decode(.state(status: .woke, detail: "open Safari"))
        #expect(st["event"] as? String == "state")
        #expect(st["status"] as? String == "woke")
        #expect(st["detail"] as? String == "open Safari")

        let tr = try decode(.transcript(final: true, text: "line 1\nline 2", woke: true))
        #expect(tr["event"] as? String == "transcript")
        #expect(tr["final"] as? Bool == true)
        #expect(tr["text"] as? String == "line 1\nline 2")
        #expect(tr["woke"] as? Bool == true)

        let act = try decode(.action(line: "click 100 200", ok: true, via: "ax"))
        #expect(act["event"] as? String == "action")
        #expect(act["line"] as? String == "click 100 200")
        #expect(act["ok"] as? Bool == true)
        #expect(act["via"] as? String == "ax")
        #expect(act["error"] == nil)

        let say = try decode(.say(text: "Done!"))
        #expect(say["event"] as? String == "say")
        #expect(say["text"] as? String == "Done!")

        let conf = try decode(.confirmRequest(id: "cf_1", action: "press cmd+w", reason: "Closes tab"))
        #expect(conf["event"] as? String == "confirm_request")
        #expect(conf["id"] as? String == "cf_1")
        #expect(conf["action"] as? String == "press cmd+w")
        #expect(conf["reason"] as? String == "Closes tab")

        let del = try decode(.chatDelegate(callID: "chat_1", prompt: "Summarize this"))
        #expect(del["event"] as? String == "chat_delegate")
        #expect(del["call_id"] as? String == "chat_1")
        #expect(del["prompt"] as? String == "Summarize this")

        let task = try decode(.taskUpdated(id: "t_1", status: "done", summary: "Opened Safari"))
        #expect(task["event"] as? String == "task_updated")
        #expect(task["id"] as? String == "t_1")
        #expect(task["status"] as? String == "done")
        #expect(task["summary"] as? String == "Opened Safari")

        let err = try decode(.error(code: "audio", message: "Mic failed"))
        #expect(err["event"] as? String == "error")
        #expect(err["code"] as? String == "audio")
        #expect(err["message"] as? String == "Mic failed")
    }

    @Test func brainToSidecarEventMappings() {
        #expect(SidecarEvent.from(label: LabelUpdated(label: "Listening"), microphoneActive: true)
            == .state(status: .listening, detail: ""))
        #expect(SidecarEvent.from(label: LabelUpdated(label: "Listening"), microphoneActive: false)
            == .state(status: .idle, detail: ""))
        #expect(SidecarEvent.from(label: LabelUpdated(label: "Thinking", detail: "Planning"), microphoneActive: true)
            == .state(status: .thinking, detail: "Planning"))
        #expect(SidecarEvent.from(label: LabelUpdated(label: "Working", detail: "Clicking"), microphoneActive: true)
            == .state(status: .working, detail: "Clicking"))
        #expect(SidecarEvent.from(label: LabelUpdated(label: "Paused"), microphoneActive: true)
            == .state(status: .paused, detail: ""))
        #expect(SidecarEvent.from(label: LabelUpdated(label: "Waiting for you"), microphoneActive: true)
            == .state(status: .paused, detail: "Waiting for you"))

        #expect(SidecarEvent.from(transcript: VoiceTranscript(text: "hello", final: false, woke: nil))
            == .transcript(final: false, text: "hello", woke: false))
        #expect(SidecarEvent.from(transcript: VoiceTranscript(text: "hey voice station scroll down", final: true, woke: true))
            == .transcript(final: true, text: "hey voice station scroll down", woke: true))

        #expect(SidecarEvent.from(wake: VoiceWake(phrase: "Hey Voice Station", text: "open Safari"))
            == .state(status: .woke, detail: "open Safari"))
        #expect(SidecarEvent.from(wake: VoiceWake(phrase: "Hey Voice Station", text: ""))
            == .state(status: .woke, detail: "Hey Voice Station"))

        let conf = SidecarEvent.from(confirmRequest: ConfirmRequest(confirmID: "c_7", cmdID: "cmd_1", summary: "Close tab", countdown: 10))
        if case .confirmRequest(let id, let action, let reason) = conf {
            #expect(id == "c_7")
            #expect(action == "Close tab")
            #expect(!reason.isEmpty)
        } else {
            Issue.record("expected confirmRequest")
        }

        #expect(SidecarEvent.from(chatDelegate: HostChatDelegate(callID: "cd_1", prompt: "Explain error"))
            == .chatDelegate(callID: "cd_1", prompt: "Explain error"))
        #expect(SidecarEvent.from(taskUpdated: TaskUpdated(taskID: "42", state: "running", title: "Send email"))
            == .taskUpdated(id: "42", status: "running", summary: "Send email"))
        #expect(SidecarEvent.from(error: ErrorEvent(code: "bad_event", message: "oops"))
            == .error(code: "bad_event", message: "oops"))
    }

    @Test func ownWindowFilterAllowSelfTargetExcludesOnlyOverlayAndDrawWindows() {
        // Default (allowSelfTarget == false): whole app excluded, except draw layer when visible.
        #expect(OwnWindowFilter.choose(includeOwn: false, drawVisible: true, drawWindows: [20],
                                       allowSelfTarget: false, overlayWindows: [10])
            == .excludeApp(except: [20]))

        // allowSelfTarget == true: never exclude the whole app, only overlay (and hidden draw) window IDs.
        let keepDraw = OwnWindowFilter.choose(includeOwn: false, drawVisible: true, drawWindows: [20],
                                              allowSelfTarget: true, overlayWindows: [10])
        #expect(keepDraw == .excludeWindows([10]))
        #expect(!keepDraw.shows(10, isOurs: true))   // overlay panel hidden
        #expect(keepDraw.shows(20, isOurs: true))    // draw layer visible
        #expect(keepDraw.shows(30, isOurs: true))    // host's own window visible!

        let hideDraw = OwnWindowFilter.choose(includeOwn: false, drawVisible: false, drawWindows: [20],
                                              allowSelfTarget: true, overlayWindows: [10])
        #expect(hideDraw == .excludeWindows([10, 20]))
        #expect(!hideDraw.shows(10, isOurs: true))
        #expect(!hideDraw.shows(20, isOurs: true))
        #expect(hideDraw.shows(30, isOurs: true))    // host's own window still visible!

        let showAll = OwnWindowFilter.choose(includeOwn: true, drawVisible: true, drawWindows: [20],
                                             allowSelfTarget: true, overlayWindows: [10])
        #expect(showAll == .excludeWindows([]))
    }
}
