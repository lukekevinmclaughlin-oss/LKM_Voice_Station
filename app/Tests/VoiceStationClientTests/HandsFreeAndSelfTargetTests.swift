import CoreGraphics
import Foundation
import Testing
@testable import VoiceStationClient
@testable import VoiceStationCore

private final class FakeMic: MicrophoneStreaming {
    var onChunk: ((Data) -> Void)?
    var onLevel: ((Double) -> Void)?
    var deviceID: UInt32?
    var starts = 0
    var stops = 0
    var running = false
    var tailOnStop: Data?
    var failStart: Error?

    func start() throws {
        if let err = failStart { throw err }
        starts += 1
        running = true
    }

    func stop() {
        guard running else { return }
        stops += 1
        running = false
        if let tail = tailOnStop { onChunk?(tail) }
    }

    func emit(_ bytes: [UInt8]) {
        onChunk?(Data(bytes))
    }
}

@Suite(.serialized) struct HandsFreeAndSelfTargetTests {

    private static func row(pid: pid_t, id: Int, layer: Int = 0, x: CGFloat = 0, y: CGFloat = 0,
                            w: CGFloat = 800, h: CGFloat = 600, owner: String = "HostApp") -> [String: Any] {
        [
            kCGWindowOwnerPID as String: pid,
            kCGWindowNumber as String: id,
            kCGWindowLayer as String: layer,
            kCGWindowAlpha as String: 1.0,
            kCGWindowOwnerName as String: owner,
            kCGWindowBounds as String: ["X": x, "Y": y, "Width": w, "Height": h],
        ]
    }

    // MARK: - allowSelfTarget

    @Test func clickStackAllowsOwnHostWindowOnlyWhenAllowSelfTargetIsTrue() {
        let ownPID: pid_t = 700
        let overlayID = 9001
        let hostWindowID = 9002
        let info: [[String: Any]] = [
            Self.row(pid: ownPID, id: overlayID, layer: 1000, owner: "Voice Station"),
            Self.row(pid: ownPID, id: hostWindowID, layer: 0, owner: "HostApp"),
        ]

        // Default (false): own process is never a valid click target.
        let blocked = Executor.clickStack(info, target: ownPID, own: ownPID,
                                          ownClickThrough: [overlayID], ownTakingClicks: [])
        #expect(blocked.count == 1)
        #expect(!blocked[0].isTarget)

        // allowSelfTarget == true: click-through overlay skipped, host window IS target.
        let allowed = Executor.clickStack(info, target: ownPID, own: ownPID,
                                          ownClickThrough: [overlayID], ownTakingClicks: [],
                                          allowSelfTarget: true, ownOverlayWindows: [UInt32(overlayID)])
        #expect(allowed.count == 1)
        #expect(allowed[0].isTarget)

        // Even if the overlay panel temporarily accepts clicks (not click-through), it is NOT a target.
        let overlayNonClickThrough = Executor.clickStack(info, target: ownPID, own: ownPID,
                                                         ownClickThrough: [], ownTakingClicks: [],
                                                         allowSelfTarget: true, ownOverlayWindows: [UInt32(overlayID)])
        #expect(overlayNonClickThrough.count == 2)
        #expect(!overlayNonClickThrough[0].isTarget)
        #expect(overlayNonClickThrough[1].isTarget)
    }

    @Test func pidAtAndDrawOverlayRespectAllowSelfTarget() {
        let ownPID: pid_t = 700
        let otherPID: pid_t = 800
        let overlayID: UInt32 = 401
        let hostID: UInt32 = 402
        let info: [[String: Any]] = [
            Self.row(pid: ownPID, id: Int(overlayID), layer: 0, x: 0, y: 0, w: 400, h: 400),
            Self.row(pid: ownPID, id: Int(hostID), layer: 0, x: 0, y: 0, w: 400, h: 400),
            Self.row(pid: otherPID, id: 403, layer: 0, x: 0, y: 0, w: 400, h: 400),
        ]
        let pt = CGPoint(x: 100, y: 100)

        // Excluding whole own PID skips both overlay and host window, landing on otherPID.
        #expect(Apps.pickPID(in: info, at: pt, excluding: [ownPID]) == otherPID)
        // Excluding only overlay window ID lands on ownPID (host window).
        #expect(Apps.pickPID(in: info, at: pt, excluding: [], excludingWindows: [overlayID]) == ownPID)

        // DrawOverlayController.pickWindow mirrors the same rule.
        let winDefault = DrawOverlayController.pickWindow(in: info, at: pt, excluding: ownPID, allowSelfTarget: false)
        #expect(winDefault?.id == 403 && winDefault?.pid == otherPID)

        let winSelf = DrawOverlayController.pickWindow(in: info, at: pt, excluding: ownPID,
                                                       allowSelfTarget: true, excludingWindows: [overlayID])
        #expect(winSelf?.id == hostID && winSelf?.pid == ownPID)
    }

    @Test func secureFieldMaskFrontIsOnTopRespectsAllowSelfTarget() {
        let ownPID: pid_t = 700
        let otherPID: pid_t = 800
        let overlayID: UInt32 = 501
        let hostID: UInt32 = 502
        let windows: [[String: Any]] = [
            Self.row(pid: ownPID, id: Int(overlayID), layer: 1000, owner: "Voice Station"),
            Self.row(pid: ownPID, id: Int(hostID), layer: 0, owner: "HostApp"),
            Self.row(pid: otherPID, id: 503, layer: 0, owner: "Finder"),
        ]
        let path: (pid_t) -> String? = { _ in "/Applications/HostApp.app/Contents/MacOS/HostApp" }

        // Default (allowSelfTarget == false): own process is skipped, so ownPID is never seen as on top.
        #expect(!SecureFieldMask.frontIsOnTop(windows, front: ownPID, excluding: ownPID, path: path))

        // allowSelfTarget == true: overlay window ID is skipped, host window matches front == ownPID.
        #expect(SecureFieldMask.frontIsOnTop(windows, front: ownPID, excluding: ownPID,
                                             excludingWindows: [overlayID], allowSelfTarget: true, path: path))
    }

    @Test func ownWindowsTracksOverlayAndDrawIDs() {
        let prevOverlays = OwnWindows.overlayWindowIDs()
        let prevDraw = OwnWindows.drawLayer()
        defer {
            OwnWindows.setOverlayWindows(prevOverlays)
            OwnWindows.setDrawWindows(prevDraw.ids, visible: prevDraw.visible)
        }
        OwnWindows.setOverlayWindows([11, 12])
        OwnWindows.setDrawWindows([21], visible: true)
        #expect(OwnWindows.overlayWindowIDs() == [11, 12])
        #expect(OwnWindows.excludedWindowIDs(includeDraw: false) == [11, 12])
        #expect(OwnWindows.excludedWindowIDs(includeDraw: true) == [11, 12, 21])
    }

    // MARK: - ClientSession hands-free, PTT in hands-free mode, and host chat delegate

    @Test func sessionCreateIncludesHandsFreeFieldsAndOwnerProof() throws {
        var cfg = SessionConfig()
        cfg.captureEnabled = false
        cfg.inputTap = false
        cfg.ownerToken = "0123456789abcdef0123456789abcdef"
        cfg.listenMode = .wakePhrase
        cfg.wakePhrase = "Hey Voice Station"
        cfg.autoAllow = true
        cfg.hostApp = HostAppInfo(name: "OmniHub", bundleID: "com.example.omnihub", supportsChatDelegate: true)
        cfg.allowSelfTarget = true
        let fakeMic = FakeMic()
        cfg.micFactory = { fakeMic }

        let session = ClientSession(config: cfg)
        #expect(session.executor.allowSelfTarget)
        var sent: [Envelope] = []
        session.connection.sentTap = { sent.append($0) }

        session.opened()
        let first = try #require(sent.first)
        #expect(first.type == EventType.sessionCreate)
        let create = try first.payload(SessionCreate.self)
        #expect(create.listen_mode == "wake_phrase")
        #expect(create.wake_phrase == "Hey Voice Station")
        #expect(create.auto_allow == true)
        #expect(create.host_app == cfg.hostApp)
        #expect(first.data["owner_nonce"]?.string != nil)
        #expect(first.data["owner_proof"]?.string != nil)

        // Verify brain proof enables continuous microphone streaming on session.created.
        let nonce = try #require(first.data["owner_nonce"]?.string)
        let brainProof = BrainLaunch.ownerProof(token: cfg.ownerToken!, role: .brain, nonce: nonce)
        let createdEnv = Envelope(
            type: EventType.sessionCreated, ts: 1,
            data: ["session": "s_1", "owner_proof": .string(brainProof)]
        )
        session.handle(createdEnv)
        #expect(session.sessionID == "s_1")
        #expect(session.continuousMicActive)
        #expect(fakeMic.running)
        #expect(fakeMic.starts == 1)

        var media: [MediaFrame] = []
        session.connection.sentMediaTap = { media.append($0) }
        fakeMic.emit([1, 2, 3, 4])
        #expect(media.count == 1)
        #expect(media[0].kind == .pcm16)
        #expect(media[0].payload == Data([1, 2, 3, 4]))

        session.close()
        #expect(!fakeMic.running)
        #expect(fakeMic.stops == 1)
    }

    @Test func pushToTalkInHandsFreeModeSwitchesStreamsEndsAndRestores() throws {
        var cfg = SessionConfig()
        cfg.captureEnabled = false
        cfg.inputTap = false
        cfg.listenMode = .wakePhrase
        cfg.wakePhrase = "Hey Voice Station"
        let fakeMic = FakeMic()
        fakeMic.tailOnStop = Data([9, 9])
        cfg.micFactory = { fakeMic }

        let session = ClientSession(config: cfg)
        var sent: [Envelope] = []
        var media: [MediaFrame] = []
        session.connection.sentTap = { sent.append($0) }
        session.connection.sentMediaTap = { media.append($0) }

        session.opened()
        session.handle(Envelope(type: EventType.sessionCreated, ts: 1, data: ["session": "s_ptt"]))
        #expect(session.continuousMicActive)
        #expect(fakeMic.running)
        sent.removeAll()
        media.removeAll()

        // Press PTT while in wake_phrase mode: switches to push_to_talk and streams audio.
        #expect(session.beginPushToTalk())
        #expect(session.pttActive)
        #expect(session.listenMode == .pushToTalk)
        #expect(fakeMic.running)
        #expect(sent.count == 1)
        #expect(sent[0].type == EventType.sessionConfig)
        #expect(try sent[0].payload(SessionConfigUpdate.self).listen_mode == "push_to_talk")
        // Pre-PTT tail was NOT sent while detaching continuous mic.
        #expect(media.isEmpty)

        // Stream PTT audio.
        fakeMic.emit([5, 6, 7, 8])
        #expect(media.count == 1)
        #expect(media[0].payload == Data([5, 6, 7, 8]))

        // Release PTT: flushes tail, sends input.audio.end, restores wake_phrase via session.config, resumes continuous mic.
        session.endPushToTalk()
        #expect(!session.pttActive)
        #expect(session.listenMode == .wakePhrase)
        #expect(session.continuousMicActive)
        #expect(fakeMic.running)

        // Tail chunk flushed before input.audio.end!
        #expect(media.count == 2)
        #expect(media[1].payload == Data([9, 9]))

        #expect(sent.count == 3)
        #expect(sent[1].type == EventType.inputAudioEnd)
        #expect(sent[2].type == EventType.sessionConfig)
        #expect(try sent[2].payload(SessionConfigUpdate.self).listen_mode == "wake_phrase")

        session.close()
    }

    @Test func sessionHandlesChatDelegateWakeTranscriptConfirmAndConfigUpdates() throws {
        var cfg = SessionConfig()
        cfg.captureEnabled = false
        cfg.inputTap = false
        cfg.listenMode = .pushToTalk
        let fakeMic = FakeMic()
        cfg.micFactory = { fakeMic }

        let session = ClientSession(config: cfg)
        var sent: [Envelope] = []
        session.connection.sentTap = { sent.append($0) }

        var delegates: [HostChatDelegate] = []
        var wakes: [VoiceWake] = []
        var transcripts: [VoiceTranscript] = []
        var confirms: [ConfirmRequest] = []
        session.events.chatDelegate = { delegates.append($0) }
        session.events.voiceWake = { wakes.append($0) }
        session.events.voiceTranscript = { transcripts.append($0) }
        session.events.confirmRequest = { confirms.append($0) }

        session.opened()
        session.handle(Envelope(type: EventType.sessionCreated, ts: 1, data: ["session": "s_ev"]))
        #expect(!fakeMic.running)
        sent.removeAll()

        // Live switch to open_mic starts continuous microphone.
        session.sendSessionConfig(listenMode: .openMic, wakePhrase: "Hey Station", autoAllow: false)
        #expect(session.listenMode == .openMic)
        #expect(session.wakePhrase == "Hey Station")
        #expect(session.autoAllow == false)
        #expect(fakeMic.running)
        #expect(sent.last?.type == EventType.sessionConfig)

        // Stopping commands sets stopped=true; a subsequent voice.wake resumes input!
        session.userStop()
        #expect(session.stopped)
        session.handle(Envelope(type: EventType.voiceWake, ts: 2, data: ["phrase": "Hey Station", "text": "open Mail"]))
        #expect(!session.stopped)
        #expect(wakes == [VoiceWake(phrase: "Hey Station", text: "open Mail")])

        session.handle(Envelope(type: EventType.voiceTranscript, ts: 3, data: ["text": "open Mail", "final": true, "woke": true]))
        #expect(transcripts == [VoiceTranscript(text: "open Mail", final: true, woke: true)])

        // host.chat.delegate -> sendChatResult -> host.chat.result
        session.handle(Envelope(type: EventType.hostChatDelegate, ts: 4, data: ["call_id": "chat_7", "prompt": "List open tasks"]))
        #expect(delegates == [HostChatDelegate(callID: "chat_7", prompt: "List open tasks")])
        session.sendChatResult(callID: "chat_7", ok: true, reply: "3 tasks open", error: nil)
        let resEnv = try #require(sent.last)
        #expect(resEnv.type == EventType.hostChatResult)
        #expect(try resEnv.payload(HostChatResult.self) == HostChatResult(callID: "chat_7", ok: true, reply: "3 tasks open", error: nil))

        // confirm.request forwards to callback instead of auto-denying when no overlay is present.
        let beforeConfirm = sent.count
        session.handle(Envelope(type: EventType.confirmRequest, ts: 5,
                                data: ["confirm_id": "cf_9", "summary": "Quit Safari", "countdown_s": 10]))
        #expect(confirms.count == 1)
        #expect(confirms[0].confirm_id == "cf_9")
        #expect(sent.count == beforeConfirm)  // did NOT auto-deny!
        session.sendConfirmReply(id: "cf_9", approved: true)
        #expect(sent.last?.type == EventType.confirmReply)
        #expect(try sent.last?.payload(ConfirmReply.self) == ConfirmReply(confirmID: "cf_9", approved: true))

        session.close()
    }
}
