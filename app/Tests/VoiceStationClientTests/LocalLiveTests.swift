import AVFoundation
import Foundation
import Testing
@testable import VoiceStationClient
@testable import VoiceStationCore

@MainActor @Suite struct LocalLiveTests {
    private let voiced = PCMChunker.littleEndian(Array(repeating: Int16(6000), count: 960))
    private let silence = Data(count: 1920)

    @Test func quietWordAfterLoudOpeningUsesTheActualRoomLevel() {
        func packet(_ amplitude: Int16) -> Data {
            PCMChunker.littleEndian(Array(repeating: amplitude, count: 960))
        }
        for steady in [false, true] {
            var vad = LocalUtterance(fast: true, allowSoftSpeech: true)
            for _ in 0..<12 { _ = vad.append(packet(85)) }
            for level: Int16 in [850, 1500, 1300, 450, 480, 600, 580] { _ = vad.append(packet(level)) }
            #expect(vad.recording)
            // A soft word fluctuates. A steady new fan should still time out.
            for i in 0..<12 {
                #expect(vad.append(packet(steady || i.isMultiple(of: 2) ? 250 : 400)) == .waiting)
            }
            var ends = 0
            for _ in 0..<16 {
                if case .speech = vad.append(packet(steady ? 250 : 85)) { ends += 1 }
            }
            #expect(ends == 1 && !vad.recording)
        }
    }

    @Test func chunksIncludeLeadInAndWaitForAPause() {
        var vad = LocalUtterance(fast: false)
        for _ in 0..<4 { #expect(vad.append(silence) == .waiting) }
        for _ in 0..<6 { #expect(vad.append(voiced) == .waiting) }
        for _ in 0..<12 { #expect(vad.append(silence) == .waiting) }
        let res = vad.append(silence)
        guard case .speech(let pcm) = res else { Issue.record("Missing speech"); return }
        #expect(pcm.count == 23 * 1920)
        #expect(pcm.starts(with: silence))
        for _ in 0..<16 { #expect(vad.append(silence) == .waiting) }
        var fast = LocalUtterance(fast: true)
        for _ in 0..<3 { _ = fast.append(voiced) }
        for _ in 0..<7 { #expect(fast.append(silence) == .waiting) }
        guard case .speech = fast.append(silence) else { Issue.record("Fast endpoint missed"); return }
    }

    @Test func backgroundAboveTheStartThresholdStillAllowsAPause() {
        let room = PCMChunker.littleEndian(Array(repeating: Int16(460), count: 960)) // −37 dBFS
        for fast in [true, false] {
            var vad = LocalUtterance(fast: fast)
            for _ in 0..<12 { #expect(vad.append(room) == .waiting) }
            for _ in 0..<8 { #expect(vad.append(voiced) == .waiting) }
            for _ in 0..<(fast ? 7 : 12) { #expect(vad.append(room) == .waiting) }
            guard case .speech = vad.append(room) else { Issue.record("Room noise masked the pause"); return }
            for _ in 0..<30 { #expect(vad.append(room) == .waiting) }
            #expect(!vad.recording)
        }
    }

    @Test func highGainInputCanFinishAndReopenAfterMultipleTurns() {
        var vad = LocalUtterance(fast: true, allowSoftSpeech: true)
        let floor = PCMChunker.littleEndian(Array(repeating: Int16(1600), count: 960)) // −26 dBFS
        for _ in 0..<4 {
            for _ in 0..<16 { _ = vad.append(floor) }
            #expect(!vad.recording)
            for _ in 0..<6 { _ = vad.append(voiced) }
            #expect(vad.recording)
            for _ in 0..<7 { #expect(vad.append(floor) == .waiting) }
            guard case .speech = vad.append(floor) else { Issue.record("Hot mic missed the pause"); return }
        }
    }

    @Test func steadyMicHumJustAboveTheThresholdDoesNotOpenAnEndlessRequest() {
        var vad = LocalUtterance(fast: true, allowSoftSpeech: true)
        let hum = PCMChunker.littleEndian(Array(repeating: Int16(185), count: 960)) // −44.96 dBFS
        for _ in 0..<90 {
            #expect(vad.append(hum) == .waiting)
            #expect(!vad.recording)
        }
        for _ in 0..<4 { _ = vad.append(voiced) }
        #expect(vad.recording)
        for _ in 0..<7 { _ = vad.append(hum) }
        guard case .speech = vad.append(hum) else { Issue.record("Missed speech above hum"); return }
    }

    @Test func quietFollowUpAfterLearningTheRoomStillNeedsVoicedAudio() {
        let room = PCMChunker.littleEndian(Array(repeating: Int16(180), count: 960)) // −45.2 dBFS
        let soft = PCMChunker.littleEndian(Array(repeating: Int16(520), count: 960)) // −36 dBFS
        for ordinaryInput in [true, false] {
            var vad = LocalUtterance(fast: true, allowSoftSpeech: ordinaryInput)
            for _ in 0..<90 { _ = vad.append(room) }
            #expect(!vad.recording)
            for _ in 0..<2 { _ = vad.append(soft) }
            _ = vad.append(room)
            #expect(!vad.recording)
            _ = vad.append(soft)
            #expect(vad.recording == ordinaryInput)
            for _ in 0..<7 { _ = vad.append(room) }
            let end = vad.append(room)
            if ordinaryInput {
                guard case .speech = end else { Issue.record("Missed the soft phrase"); return }
            } else { #expect(end == .waiting) }
        }
        var clicks = LocalUtterance(fast: true, allowSoftSpeech: true)
        for _ in 0..<10 {
            _ = clicks.append(voiced)
            _ = clicks.append(silence)
            _ = clicks.append(silence)
            #expect(!clicks.recording)
        }
    }

    @Test func moderateSpeechInSteadyBackgroundHasAnEndpoint() {
        var vad = LocalUtterance(fast: false)
        let background = PCMChunker.littleEndian(Array(repeating: Int16(300), count: 960)) // −41 dBFS
        let voice = PCMChunker.littleEndian(Array(repeating: Int16(1200), count: 960)) // −29 dBFS
        for _ in 0..<12 { _ = vad.append(background) }
        for _ in 0..<6 { _ = vad.append(voice) }
        for _ in 0..<12 { #expect(vad.append(background) == .waiting) }
        guard case .speech = vad.append(background) else { Issue.record("Missed end of speech"); return }
        for _ in 0..<10 { _ = vad.append(background) }
        #expect(!vad.recording)
        for _ in 0..<6 { _ = vad.append(voice) }
        #expect(vad.recording)
    }

    @Test func isolatedPeakDoesNotCutOffQuietSpeech() {
        var vad = LocalUtterance(fast: true)
        let soft = PCMChunker.littleEndian(Array(repeating: Int16(310), count: 960))
        for _ in 0..<6 { _ = vad.append(soft) }
        _ = vad.append(voiced)
        for _ in 0..<12 { #expect(vad.append(soft) == .waiting) }
        #expect(vad.recording)
    }

    @Test func rejectsNoiseAndDoesNotSplitLongInstructions() {
        var vad = LocalUtterance(fast: false)
        for _ in 0..<2 { _ = vad.append(voiced) }
        for _ in 0..<20 { #expect(vad.append(silence) == .waiting) }
        for _ in 0..<751 { #expect(vad.append(voiced) == .waiting) }
        for _ in 0..<12 { #expect(vad.append(silence) == .waiting) }
        #expect(vad.append(silence) == .tooLong)
    }

    func make(_ r: OnDeviceRecognizer, owner: Bool = true) -> ClientSession {
        var cfg = SessionConfig()
        cfg.mode = .dryRun
        cfg.captureEnabled = false
        cfg.inputTap = false
        cfg.onDeviceSpeech = r
        cfg.ownerToken = owner ? "fixture" : nil
        let s = ClientSession(config: cfg)
        s.brainVerified = owner
        return s
    }

    func phrase(_ s: ClientSession) {
        for _ in 0..<6 { s.localLiveAudio(voiced, seq: 1) }
        for _ in 0..<15 { s.localLiveAudio(silence, seq: 2) }
    }

    func acknowledge(_ s: ClientSession) {
        s.handle(Envelope(type: EventType.liveState, ts: 0, data: ["on": true, "provider": "local-live:device"]))
    }

    @Test func deviceTranscriptsMuteResumeEndAndTypedTurns() async throws {
        let recognizer = FakeRecognizer()
        let s = make(recognizer)
        var sent: [Envelope] = []
        s.connection.sentTap = { sent.append($0) }
        s.startLive(provider: LocalLive.device.rawValue)
        phrase(s)
        #expect(recognizer.heard.isEmpty)
        var ready = false
        s.events.localSpeechReady = { ready = true }
        acknowledge(s)
        for _ in 0..<200 where !ready { try await Task.sleep(nanoseconds: 5_000_000) }
        try #require(ready)
        phrase(s)
        for _ in 0..<100 where sent.count < 2 { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(recognizer.heard.count == 1)
        #expect(sent.last?.data["spoken"]?.bool == true)
        #expect(sent.last?.data["text"]?.string == "open safari")
        s.muteLocalLive(true)
        #expect(sent.last?.data["live_muted"]?.bool == true)
        phrase(s)
        s.sendText("the next one")
        #expect(sent.last?.data["text"]?.string == "the next one")
        s.muteLocalLive(false)
        #expect(sent.last?.data["live_muted"]?.bool == false)
        phrase(s)
        s.stopLive()
        phrase(s)
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(sent.last?.type == EventType.liveStop)
        #expect(sent.filter { $0.data["spoken"]?.bool == true }.count == 1)
        s.close()
    }

    @Test func refusesExternalServiceAndUnsupportedAppleSpeech() async throws {
        var errors: [String] = []
        for owner in [false, true] {
            let r = FakeRecognizer(onDevice: false)
            let s = make(r, owner: owner)
            s.events.liveState = { if let e = $0.error { errors.append(e) } }
            s.startLive(provider: LocalLive.device.rawValue)
            if owner { acknowledge(s) }
            try await Task.sleep(nanoseconds: 30_000_000)
            #expect(r.heard.isEmpty)
            s.close()
        }
        #expect(errors.count == 2)
        #expect(errors.first?.contains("built-in") == true)
        #expect(errors.last?.contains("language") == true)
    }
}

private final class StreamProbe: LocalSpeechStream {
    var bytes = Data()
    var ended = false
    var cancelled = false
    let report: (LocalSpeechResult) -> Void
    init(_ report: @escaping (LocalSpeechResult) -> Void) { self.report = report }
    func append(_ pcm: Data) { bytes.append(pcm) }
    func finish() { ended = true }
    func cancel() { cancelled = true }
}

private final class StreamingProbe: StreamingOnDeviceRecognizer {
    var streams: [StreamProbe] = []
    var buffered: [Data] = []
    func authorize() async -> Bool { true }
    func supportsOnDevice(_ locale: Locale) -> Bool { true }
    func stream(locale: Locale, report: @escaping (LocalSpeechResult) -> Void) -> LocalSpeechStream? {
        let stream = StreamProbe(report)
        streams.append(stream)
        return stream
    }
    func transcribe(_ pcm: Data, locale: Locale) async throws -> String {
        buffered.append(pcm)
        return "complete recording"
    }
}

private final class ReplyProbe: LocalReplySpeaker {
    let name = "test voice"
    var isSpeaking = false
    func speak(_ text: String) { isSpeaking = true }
    func stop() { isSpeaking = false }
}

extension LocalLiveTests {
    private func ready(_ recognizer: StreamingProbe) async throws -> ClientSession {
        let s = make(recognizer)
        s.startLive(provider: LocalLive.device.rawValue)
        acknowledge(s)
        try await Task.sleep(nanoseconds: 30_000_000)
        return s
    }

    @Test func loudUnrecognizedInputWarnsOnceAndRecoversWithoutACommand() async throws {
        let recognizer = StreamingProbe()
        let session = try await ready(recognizer)
        defer { session.close() }
        var changes = [Bool]()
        var sent = [Envelope]()
        session.events.localInputUnclear = { changes.append($0) }
        session.connection.sentTap = { sent.append($0) }
        for _ in 0..<149 { session.localLiveAudio(voiced, seq: 1) }
        #expect(changes.isEmpty)
        for _ in 0..<180 { session.localLiveAudio(voiced, seq: 2) }
        #expect(changes == [true])
        let stream = try #require(recognizer.streams.last)
        stream.report(.partial("Actually"))
        for _ in 0..<160 { session.localLiveAudio(voiced, seq: 3) }
        #expect(changes == [true, false])
        session.muteLocalLive(true)
        session.muteLocalLive(false)
        for _ in 0..<160 { session.localLiveAudio(voiced, seq: 4) }
        for _ in 0..<26 { session.localLiveAudio(silence, seq: 5) }
        #expect(changes == [true, false, true, false])
        for _ in 0..<160 { session.localLiveAudio(voiced, seq: 6) }
        session.muteLocalLive(true)
        #expect(changes == [true, false, true, false, true, false])
        #expect(!sent.contains { $0.type == EventType.inputTextAppend })
    }

    @Test func partialResultsPauseActiveInputButNeverBecomeTasks() async throws {
        let request = AppleOnDeviceSpeech.streamingRequest()
        #expect(request.requiresOnDeviceRecognition && request.shouldReportPartialResults)
        let r = StreamingProbe()
        let s = try await ready(r)
        defer { s.close() }
        var sent: [Envelope] = []
        var previews: [String] = []
        s.events.localPreview = { previews.append($0) }
        s.connection.sentTap = { sent.append($0) }
        s.handle(Envelope(type: EventType.labelUpdated, ts: 0, data: ["label": "Working"]))
        for _ in 0..<4 { s.localLiveAudio(silence, seq: 1) }
        for _ in 0..<6 { s.localLiveAudio(voiced, seq: 2) }
        let stream = try #require(r.streams.first)
        #expect(stream.bytes.count == 10 * voiced.count)
        #expect(!stream.ended)
        stream.report(.partial("Actually"))
        stream.report(.partial("Actually"))
        stream.report(.partial("Actually the other one"))
        #expect(previews == ["Actually", "Actually the other one"])
        #expect(sent.map(\.type) == [EventType.inputNack])
        #expect(sent.first?.data["scope"]?.string == "user-input")
        s.handle(Envelope(type: EventType.labelUpdated, ts: 0, data: ["label": "Paused"]))
        for _ in 0..<14 { s.localLiveAudio(silence, seq: 3) }
        #expect(stream.ended && stream.bytes.count == 23 * voiced.count)
        #expect(sent.count == 1)
        stream.report(.final("Actually the other one"))
        stream.report(.final("duplicate"))
        #expect(previews.last == "")
        #expect(sent.count == 2 && sent.last?.data["text"]?.string == "Actually the other one")
        #expect(sent.last?.data["spoken"]?.bool == true)
        #expect(r.buffered.isEmpty)
    }

    @Test func staleFinalAfterMuteTakeoverStopOrTypedCorrectionIsIgnored() async throws {
        let r = StreamingProbe()
        let s = try await ready(r)
        var sent: [Envelope] = []
        s.connection.sentTap = { sent.append($0) }
        for action in 0..<4 {
            phrase(s)
            let stream = try #require(r.streams.last)
            #expect(stream.ended)
            switch action {
            case 0: s.muteLocalLive(true); s.muteLocalLive(false)
            case 1: s.sendText("I meant the other button")
            case 2:
                s.handle(Envelope(type: EventType.labelUpdated, ts: 0, data: ["label": "Working"]))
                s.userInput(.interrupt)
                s.handle(Envelope(type: EventType.labelUpdated, ts: 0, data: ["label": "Paused"]))
            default: s.userStop()
            }
            #expect(stream.cancelled)
            stream.report(.final("never send this"))
        }
        #expect(sent.filter { $0.type == EventType.inputTextAppend }.count == 1)
        #expect(!sent.contains { $0.data["spoken"]?.bool == true })
        s.close()
    }

    @Test func earlySpeechEndpointRetriesTheEntireRecordingLocally() async throws {
        let r = StreamingProbe()
        let s = try await ready(r)
        defer { s.close() }
        var sent: [Envelope] = []
        s.connection.sentTap = { sent.append($0) }
        for _ in 0..<4 { s.localLiveAudio(voiced, seq: 1) }
        let stream = try #require(r.streams.first)
        stream.report(.final("send"))
        #expect(sent.isEmpty)
        phrase(s)
        for _ in 0..<100 where sent.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(sent.count == 1 && sent.first?.data["text"]?.string == "complete recording")
        #expect(r.buffered.first?.count == 23 * voiced.count)
    }

    @Test func changingSourceOnSameDeviceFlushesPlannerAudioEvenBetweenReplies() {
        let s = make(StreamingProbe())
        defer { s.close() }
        s.startLive(provider: LocalLive.planner.rawValue)
        s.handle(Envelope(type: EventType.liveState, ts: 0, data: ["on": true, "provider": "local-live:planner"]))
        s.headphoneOutput = LocalOutput(device: 7, source: 11)
        s.currentOutput = { LocalOutput(device: 7, source: 21) }
        var sent: [Envelope] = []
        s.connection.sentTap = { sent.append($0) }
        s.localLiveAudio(voiced, seq: 1)
        #expect(s.headphoneOutput == nil)
        #expect(sent.compactMap { $0.data["live_muted"]?.bool } == [true, false])
    }

    @Test func aMicGapDuringSpeakerPlaybackClearsPreReplySpeech() async throws {
        let r = StreamingProbe()
        let s = try await ready(r)
        defer { s.close() }
        var sent = [Envelope]()
        s.connection.sentTap = { sent.append($0) }
        s.speaker = ReplyProbe()
        s.speakLive = true
        for _ in 0..<6 { s.localLiveAudio(voiced, seq: 1) }
        let first = try #require(r.streams.first)
        first.report(.partial("Before"))
        s.say("Here is a reply")
        s.localLiveAudio(voiced, seq: 2)
        #expect(first.cancelled)
        first.report(.final("before and after"))
        #expect(!sent.contains { $0.type == EventType.inputTextAppend })
    }

    @Test func playbackRequiresExplicitHeadphonesAndChecksForUnplug() async throws {
        let r = StreamingProbe()
        let s = try await ready(r)
        defer { s.close() }
        let speaker = ReplyProbe()
        s.speaker = speaker
        s.speakLive = true
        s.currentOutput = { LocalOutput(device: 123, source: nil) }
        s.say("Here it is")
        phrase(s)
        #expect(r.streams.isEmpty && speaker.isSpeaking)
        s.headphoneOutput = s.currentOutput()
        phrase(s)
        #expect(!speaker.isSpeaking && r.streams.count == 1)
        r.streams.first?.report(.final("thanks"))
        s.say("hello")
        var reset = false
        s.events.outputChanged = { reset = true }
        s.currentOutput = { LocalOutput(device: 456, source: nil) }
        phrase(s)
        #expect(reset && s.headphoneOutput == nil)
        #expect(r.streams.count == 1 && speaker.isSpeaking)
    }
}

extension LocalLiveTests {
    private func sampleFrame(_ session: ClientSession, change: [Int]? = nil) -> CapturedFrame {
        let display = DisplayGeometry(id: 1, x: -1200, y: 120, widthPt: 1000, heightPt: 800, scale: 2)
        return CapturedFrame(jpeg: Data([1]), seq: 1, ts: session.clock.now(), width: 1250,
                             height: 1000, display: display, changedRect: change)
    }

    @Test func localLabelPreviewOnlyMatchesOneCertainVisibleLabel() throws {
        for phrase in ["Where is the Starred button?", "Can you point to Starred?", "Where’s Starred?", "Point out “Starred”"] {
            #expect(LocalLabelPreview.target(phrase) == "starred")
        }
        for phrase in ["Click Bluebird", "Type where is Starred", "Where is it?", "Where is A and then click B?",
                       "point to it", "point to Starred\npress enter", "Star Bluebird"] {
            #expect(LocalLabelPreview.target(phrase) == nil)
        }
        let box = CGRect(x: 0.25, y: 0.25, width: 0.25, height: 0.125)
        let match = ("Bluebird", Float(0.9), box)
        let result = LocalLabelPreview.match([match, ("Bluebird II", 1, box)], label: "bluebird")
        #expect(result == CGRect(x: 0.25, y: 0.625, width: 0.25, height: 0.125))
        #expect(LocalLabelPreview.match([match, match], label: "bluebird") == nil)
        #expect(LocalLabelPreview.match([("Bluebird", 0.3, box)], label: "bluebird") == nil)
        #expect(LocalLabelPreview.match([match], label: "blue") == nil)
    }

    private func labelSession(_ scan: @escaping LocalLabelPreview.Scan) -> ClientSession {
        var config = SessionConfig()
        config.mode = .guide
        config.inputTap = false
        config.ownerToken = "fixture"
        config.onDeviceSpeech = StreamingProbe()
        let session = ClientSession(config: config, overlay: OverlayController())
        session.brainVerified = true
        session.labelPreview = LocalLabelPreview(scan: scan)
        session.startLive(provider: LocalLive.device.rawValue)
        acknowledge(session)
        return session
    }

    @Test func previewUsesSharedGeometryAndDoesNotSendInput() throws {
        let s = labelSession { _, name, reply in
            #expect(name == "bluebird")
            reply(CGRect(x: 0.1, y: 0.25, width: 0.2, height: 0.1))
        }
        defer { s.close() }
        var events: [Envelope] = []
        s.connection.sentTap = { events.append($0) }
        s.sendText("Where is Bluebird?")
        s.offerLabelFrame(sampleFrame(s))
        let model = try #require(s.overlay?.model)
        let mark = try #require(model.ink.first)
        #expect(mark.rect == CGRect(x: -1100, y: 320, width: 200, height: 80))
        #expect(mark.shape == "highlight" && mark.clip?.count == 1)
        #expect(model.flight == nil && events.map(\.type) == [EventType.inputTextAppend])
        s.offerLabelFrame(sampleFrame(s, change: []))
        #expect(model.ink.count == 1)
        s.escapePressed()
        #expect(model.ink.isEmpty)
    }

    @Test func cancelledOrStaleOCRCannotDraw() throws {
        for reason in ["stop", "mute", "new words", "frame held", "changed pixels", "escape", "model answer"] {
            var finish: ((CGRect?) -> Void)?
            let s = labelSession { _, _, done in finish = done }
            defer { s.close() }
            s.previewLabel("Point to Search")
            s.offerLabelFrame(sampleFrame(s))
            let reply = try #require(finish)
            switch reason {
            case "stop": s.stopLive()
            case "mute": s.muteLocalLive(true)
            case "new words": s.previewLabel("Point to a different button")
            case "frame held": s.heldFrames(.noBounds, since: 0)
            case "changed pixels": s.offerLabelFrame(sampleFrame(s, change: [0, 0, 300, 160]))
            case "escape": s.escapePressed()
            default: s.dismissLocalPreview()
            }
            reply(CGRect(x: 0.1, y: 0.25, width: 0.2, height: 0.1))
            #expect(s.overlay?.model.ink.isEmpty == true)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_STATION_PRACTICE_SCREEN"] != nil))
    func practicePageWithAppleVision() async throws {
        let file = try #require(ProcessInfo.processInfo.environment["VOICE_STATION_PRACTICE_SCREEN"])
        let bytes = try Data(contentsOf: URL(fileURLWithPath: file))
        let result = await Task.detached {
            (LocalLabelPreview.read(bytes, label: "bluebird"), LocalLabelPreview.read(bytes, label: "star"))
        }.value
        let label = try #require(result.0)
        #expect(label.contains(CGPoint(x: 0.177, y: 0.448)))
        #expect(result.1 == nil)
    }
}

extension LocalLiveTests {
    @Test func watchFindsTheNextDistinctFrameAndNeverPostsAnAction() throws {
        for request in ["Watch for Bluebird", "Tell me when Bluebird appears.", "Please let me know when Bluebird appears"] {
            #expect(LocalLabelPreview.watchTarget(request) == "bluebird")
        }
        for request in ["Watch for it", "Watch for Bluebird and click it", "Tell me when Bluebird appears\npress enter"] {
            #expect(LocalLabelPreview.watchTarget(request) == nil)
        }
        var scans = 0
        let s = labelSession { _, name, reply in
            scans += 1
            #expect(name == "bluebird")
            reply(scans == 1 ? nil : CGRect(x: 0.1, y: 0.25, width: 0.2, height: 0.1))
        }
        defer { s.close() }
        var events: [Envelope] = []
        var shown: [String?] = []
        var said: [String] = []
        s.events.localWatch = { shown.append($0) }
        s.events.say = { said.append($0) }
        s.connection.sentTap = { events.append($0) }
        s.sendText("Watch for Bluebird")
        #expect(s.labelPreview.watching && shown == ["bluebird"])
        s.offerLabelFrame(sampleFrame(s))
        s.offerLabelFrame(sampleFrame(s, change: []))
        #expect(scans == 1 && said.isEmpty)
        let model = try #require(s.overlay?.model)
        var frame = sampleFrame(s, change: [40, 90, 300, 210])
        frame.seq = 3
        frame.ts += 0.5
        s.labelPreview.offer(frame, now: { frame.ts }) { rect in
            (model, .init(shape: "highlight", rect: rect, color: .blue, until: BuddyModel.now + 1))
        }
        #expect(scans == 2 && model.ink.count == 1 && !s.labelPreview.watching)
        #expect(shown == ["bluebird", nil] && said.count == 1)
        #expect(events.isEmpty && s.executor.postedCount == 0)
    }

    @Test func lateWatchResultsCannotCrossAChangeOrCancellation() {
        for reason in ["stop", "scope", "hold", "expire", "mute", "replace", "escape", "pixels"] {
            var pending: ((CGRect?) -> Void)?
            let s = labelSession { _, _, reply in pending = reply }
            defer { s.close() }
            s.sendText("Watch for Bluebird")
            var frame = sampleFrame(s)
            s.offerLabelFrame(frame)
            #expect(pending != nil)
            switch reason {
            case "stop": s.sendText("Cancel watch")
            case "scope":
                frame.display.id = 7
                s.offerLabelFrame(frame)
            case "hold": s.heldFrames(.noBounds, since: 0)
            case "expire": s.labelPreview.offer(frame, now: { frame.ts + 47 }) { _ in nil }
            case "mute": s.muteLocalLive(true)
            case "replace": s.sendText("Which item is selected?")
            case "escape": s.escapePressed()
            default: s.offerLabelFrame(sampleFrame(s, change: [0, 0, 300, 160]))
            }
            pending?(CGRect(x: 0.1, y: 0.25, width: 0.2, height: 0.1))
            #expect(s.overlay?.model.ink.isEmpty == true)
            #expect(s.labelPreview.watching == (reason == "pixels"))
        }
    }

    @Test func draftNeverSpeaksOrSurvivesItsTask() {
        let s = labelSession { _, _, _ in }
        defer { s.close() }
        var drafts: [String] = []
        var answers: [String] = []
        s.events.localReplyDraft = { drafts.append($0) }
        s.events.say = { answers.append($0) }
        func task(_ state: String) {
            s.handle(Envelope(type: EventType.taskUpdated, ts: 0, data: ["task_id": "t1", "state": .string(state), "title": "test"]))
        }
        func partial() {
            s.handle(Envelope(type: EventType.liveTranscript, ts: 0, data: ["role": "agent", "text": "Blue", "final": false]))
        }
        partial()
        task("active")
        partial()
        #expect(drafts == ["Blue"] && answers.isEmpty)
        s.handle(Envelope(type: EventType.say, ts: 0, data: ["text": "Bluebird"]))
        task("done")
        partial()
        #expect(drafts == ["Blue", ""] && answers == ["Bluebird"])
        task("active")
        partial()
        s.sendText("Correction")
        partial()
        #expect(drafts == ["Blue", "", "Blue", ""])
    }
}

@Test func appleSpeechUsesTheSelectedLanguageForDesktopVocabulary() {
    let en = Locale(identifier: "en-GB")
    let stream = AppleOnDeviceSpeech.streamingRequest(locale: en)
    #expect(stream.requiresOnDeviceRecognition && stream.shouldReportPartialResults)
    #expect(stream.contextualStrings.contains("menu bar"))
    #expect(stream.contextualStrings.contains("previous screen"))
    #expect(AppleOnDeviceSpeech.request(locale: en).contextualStrings == stream.contextualStrings)
    let other = AppleOnDeviceSpeech.streamingRequest(locale: Locale(identifier: "de-DE"))
    #expect(other.contextualStrings.isEmpty && other.requiresOnDeviceRecognition)
}

extension LocalLiveTests {
    @Test func aSecondOnsetRetainsUnfinishedSpeechAndSubmitsOnlyTheFinalRecording() async throws {
        let r = StreamingProbe()
        let s = try await ready(r)
        defer { s.close() }
        var sent: [Envelope] = []
        s.connection.sentTap = { sent.append($0) }
        phrase(s)
        let first = try #require(r.streams.first)
        first.report(.partial("Move"))
        phrase(s)
        let second = try #require(r.streams.last)
        #expect(first !== second && first.cancelled && second.ended)
        #expect(second.bytes.starts(with: first.bytes) && second.bytes.count > first.bytes.count)
        first.report(.final("Move"))
        #expect(sent.isEmpty)
        second.report(.final("Move the slider"))
        #expect(sent.count == 1 && sent.first?.data["text"]?.string == "Move the slider")
        phrase(s)
        #expect(r.streams.last?.bytes.count == first.bytes.count + 2 * silence.count)
    }

    @Test func emptyFinalWithPreviewRetriesTheWholeUtteranceOnDevice() async throws {
        let r = StreamingProbe()
        let s = try await ready(r)
        defer { s.close() }
        var sent: [Envelope] = []
        s.connection.sentTap = { sent.append($0) }
        phrase(s)
        let stream = try #require(r.streams.first)
        stream.report(.partial("Maybe"))
        stream.report(.final(" "))
        for _ in 0..<100 where sent.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(r.buffered == [stream.bytes])
        #expect(sent.count == 1 && sent.first?.data["text"]?.string == "complete recording")
    }

    @Test func followIsReadOnlyAndDropsDelayedCaptionsOnHoldOrNewRequest() throws {
        let s = labelSession { _, _, _ in }
        defer { s.close() }
        var spoken: [String] = []
        var sent: [Envelope] = []
        s.events.say = { spoken.append($0) }
        s.connection.sentTap = { sent.append($0) }
        func caption(_ token: String) {
            s.handle(Envelope(type: EventType.liveTranscript, ts: 0,
                              data: ["role": "agent", "text": "Visible change", "final": true, "follow_id": .string(token)]))
        }
        s.sendText("Follow screen changes")
        let first = try #require(s.followID)
        #expect(sent.count == 1 && sent[0].data["follow_screen"]?.string == first)
        caption("old")
        caption(first)
        #expect(spoken == ["Visible change"])
        s.sendText("Which tab?")
        caption(first)
        #expect(s.followID == nil && sent.last?.type == EventType.inputTextAppend)
        s.setScreenFollowing(true)
        let second = try #require(s.followID)
        s.heldFrames(.noBounds, since: 0)
        caption(second)
        #expect(spoken.count == 1 && s.followID == nil && s.executor.postedCount == 0)
    }
}

extension LocalLiveTests {
    @Test func marginalRoomNoiseDoesNotKeepResettingTheEndpoint() {
        var vad = LocalUtterance(fast: true)
        let room = PCMChunker.littleEndian(Array(repeating: Int16(460), count: 960))
        let bump = PCMChunker.littleEndian(Array(repeating: Int16(1130), count: 960))
        for _ in 0..<12 { _ = vad.append(room) }
        for _ in 0..<8 { _ = vad.append(voiced) }
        for _ in 0..<5 { #expect(vad.append(room) == .waiting) }
        #expect(vad.append(bump) == .waiting)
        for _ in 0..<2 { #expect(vad.append(room) == .waiting) }
        guard case .speech = vad.append(room) else { Issue.record("Transient reset the whole pause"); return }
    }
}

extension LocalLiveTests {
    @Test func quickReadingIsSeparateFromAnswerTimingAndNeverSpeaks() throws {
        let s = labelSession { _, _, _ in }
        defer { s.close() }
        var previews = [String]()
        var replies = [String]()
        var drafts = [String]()
        s.events.localReading = { previews.append($0) }
        s.events.say = { replies.append($0) }
        s.events.localReplyDraft = { drafts.append($0) }
        func read(_ text: String) {
            s.handle(Envelope(type: EventType.liveTranscript, ts: 0,
                              data: ["reading": true, "role": "agent", "text": .string(text), "final": false]))
        }
        read("1 → 2")
        s.handle(Envelope(type: EventType.taskUpdated, ts: 0,
                          data: ["task_id": "test", "state": "active", "title": "test"]))
        read("click 5 5")
        read("3 → 4")
        #expect(previews == ["3 → 4"] && replies.isEmpty && drafts.isEmpty)
        s.handle(Envelope(type: EventType.liveTranscript, ts: 0,
                          data: ["role": "agent", "text": "The number rose", "final": false]))
        #expect(previews.last == "" && drafts == ["The number rose"] && replies.isEmpty)
        s.escapePressed()
        #expect(s.executor.postedCount == 0)
    }
}

extension LocalLiveTests {
    @Test func unfinishedEnglishQuestionWaitsForContinuationAndRespectsMute() async throws {
        let r = StreamingProbe()
        let input = LocalDictation(r, locale: Locale(identifier: "en-US"), fast: true)
        var heard: [String] = []
        input.transcript = { heard.append($0) }
        input.prepare()
        try await Task.sleep(nanoseconds: 30_000_000)
        func speak() {
            for _ in 0..<6 { input.feed(voiced) }
            for _ in 0..<9 { input.feed(silence) }
        }
        speak()
        let first = try #require(r.streams.first)
        first.report(.final("How do"))
        #expect(heard.isEmpty)
        speak()
        let second = try #require(r.streams.last)
        #expect(second.bytes.starts(with: first.bytes))
        second.report(.final("How do I search?"))
        #expect(heard == ["How do I search?"])
        speak()
        r.streams.last?.report(.final("What was the"))
        input.reset()
        try await Task.sleep(nanoseconds: 550_000_000)
        #expect(heard == ["How do I search?"])
    }
}


extension LocalLiveTests {
    @Test func delayedAudioCannotCompleteAnOldCommand() async throws {
        let recognizer = StreamingProbe()
        let session = try await ready(recognizer)
        var sent: [Envelope] = []
        session.connection.sentTap = { sent.append($0) }
        for _ in 0..<6 { session.localLiveAudio(voiced, seq: 1) }
        let stream = try #require(recognizer.streams.first)
        stream.report(.partial("Click"))
        let stale = ProcessInfo.processInfo.systemUptime - 2
        for _ in 0..<12 { session.localLiveAudio(voiced, seq: 2, capturedAt: stale) }
        #expect(stream.cancelled)
        stream.report(.final("Click send"))
        #expect(!sent.contains { $0.type == EventType.inputTextAppend })
        #expect(recognizer.streams.count == 1)
        for _ in 0..<6 { session.localLiveAudio(voiced, seq: 3) }
        #expect(recognizer.streams.count == 2)
        session.stopLive()
    }

    @Test func naturalClausesPreserveAmountsTimesAndPunctuation() {
        let first = "The new total is 1,230.45 at 12:45,"
        let second = "which puts this month comfortably ahead of the previous one."
        #expect(NaturalVoices.phrases(first + " " + second) == [first, second])
        #expect(NaturalVoices.phrases("One, two, three.") == ["One, two, three."])
        let left = "The number increased from 210 to 360"
        let right = "and the background changed from grey to yellow."
        #expect(NaturalVoices.phrases(left + " " + right) == [left, right])
        let short = "The field and the label are blue."
        #expect(NaturalVoices.phrases(short) == [short])
    }

    @Test func contextSuggestionOnlyShrinksToAnAvailableSizeWithinBudget() {
        let gb: UInt64 = 1 << 30
        #expect(LocalMemoryFit.smallerContext(weightsBytes: 4 * gb, current: 8192, totalMemoryBytes: 16 * gb) == nil)
        #expect(LocalMemoryFit.smallerContext(weightsBytes: 20 * gb, current: 8192, totalMemoryBytes: 16 * gb) == nil)
        #expect(LocalMemoryFit.smallerContext(weightsBytes: 10 * gb, current: 32768, totalMemoryBytes: 16 * gb) == 16384)
    }
}


extension LocalLiveTests {
    @Test func rumbleFilterKeepsSpeechAndRejectsLowFrequencyNoiseWithoutChunkEdges() {
        func tone(_ hz: Double) -> [Int16] {
            (0..<4800).map { Int16(8000 * sin(Double($0) * (2 * Double.pi * hz / 24000))) }
        }
        var filter = SpeechHighPass()
        var low = tone(40)
        filter.process(&low)
        #expect(AudioLevel.rms(Array(low.dropFirst(480))) < 0.02)
        var voice = tone(500)
        var first = Array(voice.prefix(1200)), second = Array(voice.dropFirst(1200))
        var segmented = filter
        filter.process(&voice)
        segmented.process(&first)
        segmented.process(&second)
        #expect(voice == first + second)
        #expect(AudioLevel.rms(voice) > 0.16)
    }

    @Test func protectsSoftFinalSyllablesOnlyAfterAQuietLeadIn() {
        func chunk(_ gain: Int16) -> Data {
            PCMChunker.littleEndian(Array(repeating: gain, count: 960))
        }
        for tail in [0, 1, 4, 12] {
            var vad = LocalUtterance(fast: true, allowSoftSpeech: true)
            for _ in 0..<12 { _ = vad.append(chunk(32)) }    // −60 dBFS room
            for i in 0..<10 { _ = vad.append(chunk(i % 2 == 0 ? 790 : 1150)) }
            #expect(vad.recording)
            let count = tail >= 2 ? 12 : 8
            for i in 0..<count {
                let result = vad.append(chunk(i < tail ? 140 : 32))
                if i < count - 1 { #expect(result == .waiting) }
                else if case .speech = result {} else { Issue.record("No bounded endpoint") }
            }
            #expect(!vad.recording)
        }
    }

    @Test func fluctuatingRoomAtStartupStillAllowsSpeakingAndStopping() {
        var vad = LocalUtterance(fast: true, allowSoftSpeech: true)
        for i in 0..<90 {
            let gain: Int16 = [260, 340, 285, 395, 270, 355][i % 6]
            _ = vad.append(PCMChunker.littleEndian(Array(repeating: gain, count: 960)))
        }
        #expect(!vad.recording)
        for _ in 0..<6 { _ = vad.append(voiced) }
        #expect(vad.recording)
        for _ in 0..<7 { _ = vad.append(silence) }
        guard case .speech = vad.append(silence) else { Issue.record("Missed end"); return }
    }

    @Test func newGuideConversationIsSeparateFromARegularCommand() {
        let session = labelSession { _, _, _ in }
        var sent: [Envelope] = []
        session.connection.sentTap = { sent.append($0) }
        #expect(session.resetLocalConversation())
        #expect(sent.last?.type == EventType.sessionConfig)
        #expect(sent.last?.data["reset_guide"] == .bool(true))
        #expect(!sent.contains { $0.type == EventType.inputTextAppend })
        session.stopLive()
        #expect(!session.resetLocalConversation())
    }
}


@Test func quietRecognitionGainIsBoundedAndContinuousAcrossChunks() throws {
    let source: [Int16] = [.min, -12_000, -100, 0, 100, 12_000, .max]
    func converted(_ samples: [Int16]) throws -> [Int16] {
        let buffer = try #require(AppleOnDeviceSpeech.recognitionBuffer(PCMChunker.littleEndian(samples)))
        let data = try #require(buffer.int16ChannelData?[0])
        return Array(UnsafeBufferPointer(start: data, count: samples.count))
    }
    let output = try converted(source)
    #expect(output == output.sorted())
    #expect(output[3] == 0 && output[4] > 350 && output[2] == -output[4])
    let pieces = try converted(Array(source.prefix(3))) + converted(Array(source.dropFirst(3)))
    #expect(output == pieces)
}

extension LocalLiveTests {
    @Test func continuingFollowUsesFreshTokensAndTheOriginalDeadline() throws {
        let session = labelSession { _, _, _ in }
        defer { session.close() }
        var now = 100.0
        session.followClock = { now }
        var changes = [Bool]()
        var speech = [String]()
        session.events.followingScreen = { changes.append($0) }
        session.events.say = { speech.append($0) }
        func task(_ id: String, _ state: String) {
            session.handle(Envelope(type: EventType.taskUpdated, ts: 0,
                                    data: ["task_id": .string(id), "state": .string(state), "title": "test"]))
        }
        func caption(_ token: String) {
            session.handle(Envelope(type: EventType.liveTranscript, ts: 0,
                                    data: ["role": "agent", "text": "Updated", "final": true, "follow_id": .string(token)]))
        }
        session.setScreenFollowing(true, throughQuestions: true)
        let first = try #require(session.followID)
        session.sendText("What changed?")
        #expect(session.followID == nil)
        caption(first)
        task("a", "active")
        task("old", "done")
        #expect(session.followID == nil && speech.isEmpty)
        now = 219
        task("a", "done")
        let second = try #require(session.followID)
        #expect(first != second && changes == [true])
        caption(first)
        caption(second)
        #expect(speech == ["Updated"])
        session.sendText("Which menu?")
        task("b", "active")
        now = 221
        task("b", "done")
        #expect(changes == [true, false] && session.followID == nil && session.executor.postedCount == 0)
    }

    @Test func localAnswerWithoutATaskRestartsOnlyAnExistingFollowGrant() throws {
        let session = labelSession { _, _, _ in }
        defer { session.close() }
        func answer(_ local: Bool) {
            session.handle(Envelope(type: EventType.say, ts: 0,
                                    data: ["text": "No earlier answer", "local_answer": .bool(local)]))
        }
        session.setScreenFollowing(true, throughQuestions: true)
        let first = try #require(session.followID)
        session.sendText("Say that again")
        answer(false)
        #expect(session.followID == nil)
        answer(true)
        let next = try #require(session.followID)
        #expect(first != next)
        session.sendText("What was the first value?")
        session.muteLocalLive(true)
        answer(true)
        #expect(session.followID == nil && session.executor.postedCount == 0)
    }

    @Test func privacyAndStopCancelFollowDuringAQuestion() throws {
        for reason in 0..<5 {
            let session = labelSession { _, _, _ in }
            defer { session.close() }
            var changes = [Bool]()
            session.events.followingScreen = { changes.append($0) }
            session.setScreenFollowing(true, throughQuestions: true)
            session.sendText("Where did it go?")
            func task(_ state: String) {
                session.handle(Envelope(type: EventType.taskUpdated, ts: 0,
                                       data: ["task_id": "t1", "state": .string(state), "title": "test"]))
            }
            task("active")
            switch reason {
            case 0: session.heldFrames(.noBounds, since: 0)
            case 1: session.muteLocalLive(true); session.muteLocalLive(false)
            case 2: session.setScreenFollowing(false)
            case 3: session.sendText("Stop following")
            default: task("failed")
            }
            task("done")
            #expect(changes == [true, false] && session.followID == nil)
        }
    }

    @Test func aShortenedFinalGetsOneNewLocalPassAndNeverExecutesThePreview() async throws {
        let r = StreamingProbe()
        let session = try await ready(r)
        defer { session.close() }
        var sent = [Envelope]()
        session.connection.sentTap = { sent.append($0) }
        phrase(session)
        let stream = try #require(r.streams.first)
        stream.report(.partial("Close the window tomorrow"))
        stream.report(.final("Close the window."))
        for _ in 0..<100 where r.buffered.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(r.buffered.count == 1)
        #expect(sent.filter { $0.type == EventType.inputTextAppend }.map { $0.data["text"]?.string } == ["complete recording"])
        #expect(!LocalDictation.lostEnding(final: "Blue.", partial: "Blue!"))
        #expect(!LocalDictation.lostEnding(final: "one", partial: "two more"))
    }

    @Test func syntheticLongSessionKeepsOnlyTheCurrentUtterance() {
        var detector = LocalUtterance(fast: true, allowSoftSpeech: true)
        let speech = PCMChunker.littleEndian(Array(repeating: Int16(1024), count: 960))
        var complete = 0, largest = 0
        for _ in 0..<1200 {
            for packet in [silence, silence, silence, voiced, speech, voiced, speech, voiced] {
                _ = detector.append(packet)
            }
            for _ in 0..<10 {
                if case .speech(let pcm) = detector.append(silence) {
                    complete += 1
                    largest = max(largest, pcm.count)
                }
            }
        }
        #expect(complete == 1200 && largest <= 20 * speech.count && !detector.recording)
    }
}

extension LocalLiveTests {
    @Test func provisionalReadingRequiresUnchangedFinalAndTask() throws {
        for value in ["43", "07", "-5", "28.12", "-0.001"] {
            let item = try #require(SpokenReading(value, task: "turn"))
            #expect(item.matches(value, task: "turn"))
            #expect(!item.matches(value, task: "other"))
            #expect(!item.matches(value, task: nil))
            #expect(!item.matches(value + "0", task: "turn"))
            #expect(!item.matches(value + ".", task: "turn"))
        }
        for text in ["", "12 → 39", "12-45", ".4", "+2", "6\n", "42 ", "１２", "3,000",
                     "1234567890123", "0.1234567", "Follow my screen"] {
            #expect(SpokenReading(text, task: "turn") == nil)
        }
        #expect(SpokenReading("12", task: "") == nil)
    }

    @Test func provisionalComparisonCannotReplaceAQualifiedOrReorderedAnswer() throws {
        let reading = try #require(SpokenReading.prediction("-3.4 → 07", task: "turn"))
        let sentence = "The number changed from -3.4 to 07"
        #expect(reading.value == sentence + ".")
        #expect(reading.matches(sentence, task: "turn"))
        #expect(reading.matches(sentence + ".", task: "turn"))
        #expect(!reading.matches(sentence, task: "other"))
        #expect(!reading.matches(sentence, task: nil))
        for answer in ["The number changed from 07 to -3.4.", sentence + "0", "Possibly " + sentence,
                       sentence + " and the background changed.", "-3.4 to 07", "07", sentence + "?"] {
            #expect(!reading.matches(answer, task: "turn"))
        }
        for text in ["1 → 1", "4 → 3 → 2", "3 → -", "A → 2", " 12 → 39", "12 → 39\n", "5 → ６"] {
            #expect(SpokenReading.prediction(text, task: "turn") == nil)
        }
        #expect(SpokenReading.prediction("42", task: "turn") == SpokenReading("42", task: "turn"))
    }

    @Test func guideProtectsQuietEndingsOnlyInLoudRooms() {
        for enabled in [true, false] {
            var detector = LocalUtterance(fast: true, allowSoftSpeech: true)
            detector.protectNoisySpeech = enabled
            let floor = PCMChunker.littleEndian(Array(repeating: Int16(460), count: 960))
            for _ in 0..<18 { _ = detector.append(floor) }
            for _ in 0..<9 { _ = detector.append(voiced) }
            #expect(detector.recording)
            for _ in 0..<10 { _ = detector.append(floor) }
            #expect(detector.recording == enabled)
            for _ in 0..<10 { _ = detector.append(floor) }
            #expect(!detector.recording)
        }
    }

    @Test func moderateNoiseDoesNotCancelAPendingLoudRoomRead() {
        var vad = LocalUtterance(fast: true, allowSoftSpeech: true)
        vad.protectNoisySpeech = true
        func packet(_ value: Int16) -> Data {
            PCMChunker.littleEndian(Array(repeating: value, count: 960))
        }
        for _ in 0..<18 { _ = vad.append(packet(510)) }
        for _ in 0..<10 { _ = vad.append(voiced) }
        for _ in 0..<16 { _ = vad.append(packet(510)) }
        #expect(!vad.recording)
        vad.awaitingGuideFinal = true
        for amplitude: Int16 in [840, 890, 840, 940, 850] { _ = vad.append(packet(amplitude)) }
        #expect(!vad.recording)
        for _ in 0..<5 { _ = vad.append(voiced) }
        #expect(vad.recording && vad.leadIn.count >= 10 * voiced.count)
    }

    @Test func emptyFinalsWithoutSpeechDoNotCreateGuideTurns() async throws {
        let recognizer = StreamingProbe()
        let input = LocalDictation(recognizer, locale: Locale(identifier: "en-US"), fast: true)
        input.guideTranscriber = GuideTranscriber { _ in
            Issue.record("Silent bursts should not trigger another speech model")
            return "unrequested turn"
        }
        var heard = [String]()
        input.transcript = { heard.append($0) }
        input.prepare()
        try await Task.sleep(nanoseconds: 50_000_000)
        for _ in 0..<20 {
            for _ in 0..<12 { input.feed(silence) }
            for _ in 0..<5 { input.feed(voiced) }
            for _ in 0..<10 { input.feed(silence) }
            let stream = try #require(recognizer.streams.last)
            #expect(stream.ended)
            stream.report(.final(""))
            await Task.yield()
        }
        #expect(recognizer.streams.count == 20 && recognizer.buffered.isEmpty && heard.isEmpty)
        for _ in 0..<5 { input.feed(voiced) }
        for _ in 0..<10 { input.feed(silence) }
        recognizer.streams.last?.report(.final("stop"))
        #expect(heard == ["stop"])
    }

    @Test func fullGuideRecognitionIsSingleUseAndCanBeCancelled() async throws {
        let recognizer = StreamingProbe()
        let input = LocalDictation(recognizer, locale: Locale(identifier: "en-US"), fast: true)
        var heard = [String]()
        input.transcript = { heard.append($0) }
        input.prepare()
        try await Task.sleep(nanoseconds: 50_000_000)
        func utterance() throws -> StreamProbe {
            for _ in 0..<6 { input.feed(voiced) }
            for _ in 0..<10 { input.feed(silence) }
            return try #require(recognizer.streams.last)
        }
        input.guideTranscriber = GuideTranscriber { _ in
            try? await Task.sleep(nanoseconds: 50_000_000)
            return "stale"
        }
        let first = try utterance()
        first.report(.partial("unfinished"))
        first.report(.final(""))
        try await Task.sleep(nanoseconds: 10_000_000)
        input.reset()
        try await Task.sleep(nanoseconds: 70_000_000)
        #expect(heard.isEmpty && first.cancelled)
        input.guideTranscriber = GuideTranscriber { _ in "whole question" }
        let next = try utterance()
        next.report(.partial("unfinished preview"))
        next.report(.failed)
        for _ in 0..<100 where heard.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        next.report(.final("too late"))
        #expect(heard == ["whole question"] && recognizer.buffered.isEmpty)
        input.guideTranscriber = GuideTranscriber { _ in throw OnDeviceSpeechError.notOnDevice }
        let unavailable = try utterance()
        unavailable.report(.partial("next question"))
        unavailable.report(.failed)
        for _ in 0..<100 where heard.count == 1 { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(heard == ["whole question", "complete recording"])
        #expect(recognizer.buffered.count == 1)
    }
}

extension LocalLiveTests {
    @Test func inputRestartInvalidatesAnOldFinalAndKeepsTheNextUtterance() async throws {
        let recognizer = StreamingProbe()
        let session = try await ready(recognizer)
        defer { session.close() }
        var sent: [Envelope] = []
        session.connection.sentTap = { sent.append($0) }
        for _ in 0..<6 { session.localLiveAudio(voiced, seq: 1) }
        let old = try #require(recognizer.streams.first)
        old.report(.partial("Click"))
        session.localInputDiscontinuity()
        #expect(old.cancelled)
        phrase(session)
        let fresh = try #require(recognizer.streams.last)
        #expect(fresh !== old)
        old.report(.final("Click send"))
        fresh.report(.final("What is visible?"))
        #expect(sent.filter { $0.type == EventType.inputTextAppend }.map { $0.data["text"]?.string } == ["What is visible?"])
        #expect(!sent.contains { $0.data["live_muted"] != nil })
        session.muteLocalLive(true)
        sent.removeAll()
        session.localInputDiscontinuity()
        phrase(session)
        #expect(sent.isEmpty && recognizer.streams.count == 2)
    }

    @Test func plannerTimelineResetDoesNotReopenMutedInput() {
        let s = make(StreamingProbe())
        defer { s.close() }
        s.startLive(provider: LocalLive.planner.rawValue)
        s.handle(Envelope(type: EventType.liveState, ts: 0, data: ["on": true, "provider": "local-live:planner"]))
        var sent: [Envelope] = []
        s.connection.sentTap = { sent.append($0) }
        s.localInputDiscontinuity()
        s.muteLocalLive(true)
        s.localInputDiscontinuity()
        #expect(sent.compactMap { $0.data["live_muted"]?.bool } == [true, false, true])
    }
}

extension LocalLiveTests {
    @Test func moderateRoomProtectsSoftEndingsOnlyForGuideWithSpeech() async throws {
        let room = PCMChunker.littleEndian(Array(repeating: Int16(92), count: 960)) // −51 dBFS
        for enabled in [false, true] {
            var detector = LocalUtterance(fast: true, allowSoftSpeech: true)
            detector.protectNoisySpeech = enabled
            for _ in 0..<18 { _ = detector.append(room) }
            for _ in 0..<8 { _ = detector.append(voiced) }
            #expect(detector.recording && !detector.noisyRoom)
            for _ in 0..<9 { _ = detector.append(room) }
            #expect(detector.recording == enabled)
            for _ in 0..<7 { _ = detector.append(room) }
            #expect(!detector.recording)
        }

        let r = StreamingProbe()
        let input = LocalDictation(r, locale: Locale(identifier: "en-US"), fast: true)
        input.guideTranscriber = GuideTranscriber { _ in "whole sentence" }
        var heard = [String]()
        input.transcript = { heard.append($0) }
        input.prepare()
        try await Task.sleep(nanoseconds: 50_000_000)
        for preview in ["", "…", "whole"] {
            for _ in 0..<18 { input.feed(room) }
            for _ in 0..<8 { input.feed(voiced) }
            let stream = try #require(r.streams.last)
            stream.report(.partial(preview))
            for _ in 0..<16 { input.feed(room) }
            if preview != "whole" {
                #expect(stream.ended && input.fullGuideReads == 0)
                stream.report(.final(""))
                #expect(heard.isEmpty)
            }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(input.fullGuideReads == 1 && heard == ["whole sentence"])
        input.reset()
    }
}

extension LocalLiveTests {
    @Test func clippedGuideQuestionGetsOneLocalReadWithBoundedGain() async throws {
        let r = StreamingProbe()
        let input = LocalDictation(r, locale: Locale(identifier: "en-US"), fast: true)
        var heard = [String](), clips = [Data]()
        input.transcript = { heard.append($0) }
        input.guideTranscriber = GuideTranscriber { audio in
            clips.append(audio)
            return "What number do you see now?"
        }
        var ready = false
        input.prepared = { ready = true }
        input.prepare()
        for _ in 0..<50 where !ready { try await Task.sleep(nanoseconds: 5_000_000) }
        // Vary the level across frames. A constant tone is rejected as hum.
        for value: Int16 in [640, 1050, 800, 1160, 740, 450] {
            input.feed(PCMChunker.littleEndian(Array(repeating: value, count: 960)))
        }
        for _ in 0..<10 { input.feed(silence) }
        let first = try #require(r.streams.last)
        first.report(.partial("What number do"))
        first.report(.final("what number do."))
        for _ in 0..<80 where heard.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        first.report(.final("duplicate"))
        #expect(heard == ["What number do you see now?"])
        #expect(clips == [GuideTranscriber.liftQuietSpeech(first.bytes)])
        #expect(clips.first != first.bytes)
        #expect(GuideTranscriber.liftQuietSpeech(silence) == silence)
        let peaks = PCMChunker.littleEndian([Int16.min, 120, 0, Int16.max])
        #expect(GuideTranscriber.liftQuietSpeech(peaks) == peaks)
        #expect(r.buffered.isEmpty)
    }

    @Test func incompleteGuideQuestionNeverSubmitsADifferentRequestOrAStaleRead() async throws {
        let r = StreamingProbe()
        let input = LocalDictation(r, locale: Locale(identifier: "en-US"), fast: true)
        var heard = [String](), warnings = [Bool]()
        input.transcript = { heard.append($0) }
        input.unclearInput = { warnings.append($0) }
        var ready = false
        input.prepared = { ready = true }
        input.prepare()
        for _ in 0..<50 where !ready { try await Task.sleep(nanoseconds: 5_000_000) }
        func finish(_ line: String) {
            for _ in 0..<6 { input.feed(voiced) }
            for _ in 0..<10 { input.feed(silence) }
            r.streams.last?.report(.final(line))
        }
        input.guideTranscriber = GuideTranscriber { _ in "Click Delete" }
        finish("What was the")
        for _ in 0..<200 where warnings.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(heard.isEmpty && warnings.contains(true))
        input.guideTranscriber = GuideTranscriber { _ in
            try? await Task.sleep(nanoseconds: 60_000_000)
            return "What did you hear?"
        }
        finish("What did you")
        try await Task.sleep(nanoseconds: 10_000_000)
        input.reset()
        try await Task.sleep(nanoseconds: 90_000_000)
        #expect(heard.isEmpty)
        finish("What colour is that?")
        #expect(heard == ["What colour is that?"])
    }
}

@Test func recentLiveSpeechRequiresAnExactFinalAndExpires() {
    var recent = RecentSpeech()
    recent.save("009.4", audio: Data([1]), now: 4)
    #expect(recent.contains("009.4", now: 5))
    #expect(!recent.contains("9.4", now: 5))
    #expect(!recent.contains("009.4", now: 64))
    #expect(recent.lookup("009.4", now: 5) == Data([1]))
    for other in ["9.4", "009.4.", "-009.4"] {
        #expect(recent.lookup(other, now: 5) == nil)
    }
    #expect(recent.lookup("009.4", now: 64) == nil)
    for i in 1...7 { recent.save(String(i), audio: Data([UInt8(i)]), now: 100) }
    #expect(recent.lookup("1", now: 101) == nil)
    #expect(recent.lookup("2", now: 101) == Data([2]))
    recent.save("large", audio: Data(count: 192_001), now: 101)
    #expect(recent.lookup("large", now: 101) == nil)
}

#if DEBUG
extension LocalLiveTests {
    @Test func neuralWorkerSleepsUntilNeededAndReleasesOnIdleAndSessionExit() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("vs-idle-\(UUID().uuidString)")
        let binary = root.appendingPathComponent("python/bin/python3")
        try fm.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        // No real synthesis, microphone, speakers or network.
        try Data("#!/bin/sh\nexec /bin/sleep 30\n".utf8).write(to: binary)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
        let neural = NeuralSpeech(root: root, speaker: 3, rate: 0.5, fallback: SystemSpeech(), idleSeconds: 0.15)
        let s = make(FakeRecognizer())
        defer { s.close() }
        s.speaker = neural
        #expect(neural.workerPID == nil)
        s.startLive(provider: LocalLive.device.rawValue)
        #expect(neural.workerPID == nil)
        s.speakLive = true
        let original = try #require(neural.workerPID)
        s.stopSpeaking()
        #expect(neural.workerPID == original)
        for _ in 0..<150 where neural.workerPID != nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(neural.workerPID == nil)
        neural.prepareForSpeech()
        #expect(neural.workerPID != nil && neural.workerPID != original)
        neural.handleMemoryPressure(.warning)
        #expect(neural.workerPID == nil)
        neural.prepareForSpeech()
        #expect(neural.workerPID == nil)
        neural.handleMemoryPressure(.normal)
        neural.prepareForSpeech()
        #expect(neural.workerPID != nil)
        let rendering = try #require(neural.workerPID)
        neural.prepareReading("47", task: "reading")
        neural.handleMemoryPressure(.critical)
        #expect(neural.workerPID == rendering)
        neural.discardReading()
        #expect(neural.workerPID == nil)
        neural.prepareReading("23", task: "another")
        #expect(neural.workerPID == nil)
        neural.handleMemoryPressure(.normal)
        neural.prepareForSpeech()
        #expect(neural.workerPID != nil)
        s.speakLive = false
        #expect(neural.workerPID == nil)
        s.speakLive = true
        #expect(neural.workerPID != nil)
        s.stopLive()
        #expect(neural.workerPID == nil)
        neural.prepareForSpeech()
        s.close()
        #expect(neural.workerPID == nil)
    }
}
#endif
