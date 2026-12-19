import Foundation
import VoiceStationClient
import VoiceStationCore
import Testing
@testable import VoiceStationApp

private struct MicFailure: Error {}

private final class FakeMic: MicrophoneStreaming {
    var onChunk: ((Data) -> Void)?
    var onLevel: ((Double) -> Void)?
    var deviceID: UInt32?
    var startError: Error?
    private(set) var starts = 0
    private(set) var stops = 0

    func start() throws {
        starts += 1
        if let startError { throw startError }
    }

    func stop() { stops += 1 }

    func emit(_ data: Data = Data([0, 0])) { onChunk?(data) }
}

@MainActor
private func watchState(_ mic: FakeMic) -> AppState {
    KeychainStore.service = "com.lkm.voice-station.listening-watch-tests"
    let suite = "com.lkm.voice-station.listening-watch-tests"
    let store = UserDefaults(suiteName: suite)!
    store.removePersistentDomain(forName: suite)
    let s = AppState(store: store, mic: mic)
    s.keyIsSaved = { _ in false }
    s.chatgptSignIn = .chatgpt
    s.speechModel = ""
    s.provider = "OpenAI"
    s.model = "gpt-6-luna"
    s.captureMode = .screen
    s.voiceOn = true
    s.consent = Disclosure.Consent(accepted: Set(s.recipients(includeLive: true)))
    s.startAudioWatch = { _ in { } }  // no timer in tests: tests call the check directly
    s.readPermissions = { .init(screenRecording: true, accessibility: true, microphone: .allowed) }
    s.recordReadiness = { _ in }
    s.session = ClientSession(config: SessionConfig())
    s.status = .connected
    return s
}

// MARK: - Pure watchdog

@Test func watchWarnsOnceAfterNoAudioAndRecoversWhenAudioReturns() {
    var watch = MicrophoneAudioWatch(timeout: 2)
    watch.start(now: 10)
    let beforeTimeout = watch.check(now: 11.9)
    #expect(!beforeTimeout)
    let first = watch.check(now: 12)
    #expect(first)
    let repeatTick = watch.check(now: 15)
    #expect(!repeatTick, "one warning per stall, not one per tick")
    let recovered = watch.pcm(now: 16)
    #expect(recovered, "audio ends the warned stall")
    let again = watch.pcm(now: 16.1)
    #expect(!again, "normal audio after recovery is not another recovery")
    let early = watch.check(now: 17.9)
    #expect(!early)
    let nextStall = watch.check(now: 18.1)
    #expect(nextStall, "a new stall warns again once")
}

@Test func watchIgnoresAudioAfterStopAndTracksQuietPCMAsAudio() {
    var watch = MicrophoneAudioWatch(timeout: 2)
    watch.start(now: 0)
    let quiet = watch.pcm(now: 1)
    #expect(!quiet, "silent PCM still counts: it is a callback")
    let quietTick = watch.check(now: 2.9)
    #expect(!quietTick)
    let stalled = watch.check(now: 3.0)
    #expect(stalled)
    watch.stop()
    let stopped = watch.check(now: 10)
    #expect(!stopped)
    let late = watch.pcm(now: 10.1)
    #expect(!late, "late PCM after stop is ignored")
    watch.start(now: 20)
    let freshTick = watch.check(now: 21.9)
    #expect(!freshTick)
    let stalledAgain = watch.check(now: 22)
    #expect(stalledAgain)
}

// MARK: - Push to talk

@MainActor @Test func pushToTalkWarnsWhenNoPCMArrivesAndClearsOnRecovery() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 100
    state.audioClock = { now }

    state.startListening()
    #expect(state.listening && mic.starts == 1)
    #expect(state.overlay.model.state == .listening)

    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    // Still stalled: no repeated warning.
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    // Silent PCM still counts and clears the warning back to Listening.
    mic.emit(Data(repeating: 0, count: 1920))
    #expect(state.overlay.model.state == .listening)
    now += 1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .listening)

    state.stopListening()
    #expect(!state.listening && mic.stops == 1)
    #expect(state.overlay.model.state == .thinking)
}

@MainActor @Test func shortPressStopsWithoutWarningAndLateCallbackIsIgnored() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 10
    state.audioClock = { now }

    state.startListening()
    let oldChunk = mic.onChunk
    now += 1
    state.stopListening()
    #expect(state.overlay.model.state == .thinking)

    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .thinking, "a stopped short press never warns")

    state.startListening()
    now += 0.5
    oldChunk?(Data([0, 0]))  // late callback from the earlier capture run
    now += 1.6  // 2.1 s since the new run started, with no new-run PCM
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)
    state.stopListening()
}

@MainActor @Test func failedMicStartDoesNotLeaveTheWatchRunning() {
    let mic = FakeMic()
    mic.startError = MicFailure()
    let state = watchState(mic)
    var now: TimeInterval = 0
    state.audioClock = { now }

    state.startListening()
    #expect(!state.listening)
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == "Microphone unavailable")

    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == "Microphone unavailable")
}

// MARK: - Live

@MainActor @Test func liveWarnsRecoversAndWarnsAgainOnANewStall() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 50
    state.audioClock = { now }

    state.setLive(true)
    #expect(state.live && mic.starts == 1)

    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    mic.emit(Data(repeating: 0, count: 1920))
    #expect(state.overlay.model.state == .listening)

    // The stream stalls again after recovering: warn once more.
    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)

    state.endLive(notify: false)
    #expect(!state.live && mic.stops == 1)
    #expect(state.overlay.model.state == .idle)
    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .idle, "ended Live never warns")
}

@MainActor @Test func modeChangeThatEndsLiveStopsTheWatch() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 100
    state.audioClock = { now }
    state.autoStartBrain = true
    state.brainURL = "ws://127.0.0.1:8765/v1/session"
    state.ensureBrain = { _, done in done(.failed("The brain could not start.")) }

    state.setLive(true)
    #expect(state.live && mic.starts == 1)

    state.mode = .guide  // closes the session and reconnects; the brain fails
    #expect(!state.live && mic.stops == 1)

    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText != AppState.noAudioWarning)
}

// MARK: - A stall that goes on (review round 2)

/// The overlay's own 4 s error reset, run through its real code path.
@MainActor
private func runOverlayErrorReset(_ state: AppState) {
    state.overlay.model.advance(pointer: .zero, now: BuddyModel.now + 5)
}

@MainActor @Test func liveStaysWarnedThroughTheOverlayResetAndThenStops() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 100
    state.audioClock = { now }
    state.setLive(true)

    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    runOverlayErrorReset(state)
    #expect(state.overlay.model.state == .idle)  // the reset ran
    now += 0.25
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error, "the warning stays while the stall goes on")
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)
    #expect(state.live && mic.stops == 0)

    now = 100 + AppState.micStopAfter - 0.1
    state.checkMicrophoneAudio()
    #expect(state.live, "not stopped before micStopAfter")

    now = 100 + AppState.micStopAfter
    state.checkMicrophoneAudio()
    #expect(!state.live && mic.stops == 1, "Live ends")
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.liveMicStopped)

    now += 30
    state.checkMicrophoneAudio()  // stopped: nothing more
    #expect(mic.stops == 1)
}

@MainActor @Test func pushToTalkStaysWarnedThroughTheOverlayResetAndThenStops() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 10
    state.audioClock = { now }
    state.startListening()

    now += 2.1
    state.checkMicrophoneAudio()
    runOverlayErrorReset(state)
    now += 0.25
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    now = 10 + AppState.micStopAfter
    state.checkMicrophoneAudio()
    #expect(!state.listening && mic.stops == 1, "push to talk stops listening")
    #expect(state.overlay.model.labelText == AppState.talkMicStopped)
}

@MainActor @Test func soundAfterTheOverlayResetShowsListeningAgain() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 50
    state.audioClock = { now }
    state.setLive(true)

    now += 2.1
    state.checkMicrophoneAudio()
    runOverlayErrorReset(state)
    #expect(state.overlay.model.state == .idle)

    mic.emit(Data(repeating: 0, count: 1920))
    #expect(state.overlay.model.state == .listening, "the mic is hearing again")
    now = 50 + AppState.micStopAfter + 1
    state.checkMicrophoneAudio()
    #expect(state.live, "sound came back: no stop")
    state.endLive(notify: false)
}

@MainActor @Test func theFirstWarningNeverAnswersAPendingConfirmation() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 0
    state.audioClock = { now }
    state.setLive(true)
    var answers: [(String, Bool)] = []
    state.overlay.model.onConfirm = { answers.append(($0, $1)) }

    // The question is already up when the stall is first noticed.
    state.overlay.model.requestConfirm(id: "c1", summary: "Send the email", countdown: 30)
    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .waiting && state.overlay.model.confirm != nil)
    #expect(answers.isEmpty, "the warning did not answer it")

    // Once the user answers (here: no) and the pill is free, the warning shows.
    state.overlay.model.answerConfirm(false)
    #expect(state.overlay.model.confirm == nil)
    state.overlay.model.set(state: .idle)
    now += 0.25
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)
    state.endLive(notify: false)
}

@MainActor @Test func aPendingConfirmationIsNeverOverriddenByTheMicState() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 0
    state.audioClock = { now }
    state.setLive(true)

    now += 2.1
    state.checkMicrophoneAudio()
    state.overlay.model.requestConfirm(id: "c1", summary: "Send the email", countdown: 30)
    #expect(state.overlay.model.state == .waiting)

    now += 0.25
    state.checkMicrophoneAudio()  // the warning does not cover the question
    #expect(state.overlay.model.state == .waiting && state.overlay.model.confirm != nil)
    mic.emit(Data(repeating: 0, count: 1920))  // nor does the recovery
    #expect(state.overlay.model.state == .waiting && state.overlay.model.confirm != nil)
    state.endLive(notify: false)
}

@MainActor @Test func barMuteKeepsTheConversationButClosesTheDevice() {
    let mic = FakeMic()
    let state = watchState(mic)
    state.wire(state.session!)
    state.toggleVoice()
    #expect(state.live && state.micOpen)
    state.toggleVoice()
    #expect(state.live && state.liveMuted && !state.micOpen)
    #expect(mic.stops == 1)
    state.checkMicrophoneAudio()
    state.toggleVoice()
    #expect(state.live && state.micOpen && mic.starts == 2)
    state.session?.userStop()
    #expect(!state.live && !state.micOpen && mic.stops == 2)
    #expect(state.liveStarted == nil && state.label == .paused)
}

@MainActor @Test func barStopDiscardsAnUnfinishedHoldAndCancelsPendingRequests() {
    let mic = FakeMic()
    let state = watchState(mic)
    state.wire(state.session!)
    state.preferredInput = .pushToTalk
    state.toggleVoice()
    #expect(state.listening && state.micOpen)
    state.stop()
    #expect(!state.listening && mic.stops == 1)
    #expect(state.session?.stopped == true)
    #expect(state.connectHandsFree == nil)
}

@MainActor @Test func actionSpeedAppliesToOpenSessionsAndSettingsPersist() {
    let state = watchState(FakeMic())
    state.wire(state.session!)
    state.speed = 0
    #expect(state.session?.actionInterval == 0.55)
    state.speed = 1
    #expect(state.session?.actionInterval == 0)
    state.instructions = "Use Safari"
    #expect(state.wakePhrase == "Station")
    state.preferredInput = .wakePhrase
    state.wakePhrase = "Hey Station"
    state.keepFocus = true
    let restored = AppState(store: state.defaults)
    #expect(restored.instructions == "Use Safari")
    #expect(restored.keepFocus && restored.preferredInput == .wakePhrase && restored.wakePhrase == "Hey Station")
}

@MainActor @Test func localLiveDoesNotUseTheHostedPickerOrFallBackToAHold() throws {
    let mic = FakeMic()
    let s = watchState(mic)
    s.autoStartBrain = true
    s.preferredInput = .live
    s.voiceEngine = .openai
    s.liveProvider = "openai-realtime:hosted"
    var api = ProviderConnection.from(preset: try #require(ProviderPreset.named("custom")))
    api.baseUrl = "http://127.0.0.1:8081/v1"
    api.keyless = true
    s.connections = [api]
    s.activePlanner = .connection(connectionID: api.id, modelID: "my-local-vision")
    s.consent = Disclosure.Consent(accepted: Set(s.recipients(includeLive: true)))
    #expect(s.selectedLiveProvider == "local-live:device")
    #expect(s.keyAccountsForBrain.isEmpty && s.recipients(includeLive: true).isEmpty)
    #expect(s.replyEngine == .system)
    #expect(s.brainArguments.suffix(4) == ["--decider", "local", "--stt", "off"])
    s.toggleVoice()
    #expect(s.live && !s.listening && mic.starts == 1)
    s.toggleVoice()
    #expect(s.live && s.liveMuted && !s.micOpen)
    s.toggleVoice()
    #expect(s.live && !s.liveMuted && mic.starts == 2)
    s.activePlanner = .builtin
    #expect(!s.live && !s.micOpen && mic.stops == 2)
    #expect(s.selectedLiveProvider == "openai-realtime:hosted")
}

@MainActor @Test func localLiveWithAnUnloadedModelOrRemoteBrainNeverOpensTheMic() {
    let mic = FakeMic()
    let s = watchState(mic)
    s.autoStartBrain = true
    s.activePlanner = .localModel(modelID: "gguf:/offline", displayName: "Local example")
    #expect(s.selectedLiveProvider == "local-live:device")
    s.setLive(true)
    #expect(!s.live && mic.starts == 0 && s.answer?.contains("Load & use") == true)
    s.speechModel = "whisper:small"
    #expect(s.selectedLiveProvider == "local-live:planner")
    #expect(s.localSpeechLabel == "Whisper Small")
    s.brainURL = "wss://remote.example/v1/session"
    s.setLive(true)
    #expect(!s.live && mic.starts == 0 && s.answer?.contains("built-in") == true)
}

@MainActor @Test func localLiveReopensAStalledMicrophoneOnlyOnceAndIgnoresOldAudio() throws {
    let mic = FakeMic()
    let state = watchState(mic)
    state.autoStartBrain = true
    state.preferredInput = .live
    var api = ProviderConnection.from(preset: try #require(ProviderPreset.named("custom")))
    api.baseUrl = "http://127.0.0.1:8081/v1"
    api.keyless = true
    state.connections = [api]
    state.activePlanner = .connection(connectionID: api.id, modelID: "local-vision")
    state.consent = Disclosure.Consent(accepted: Set(state.recipients(includeLive: true)))
    var now: TimeInterval = 100
    state.audioClock = { now }
    state.toggleVoice()
    defer { state.stop() }
    let old = try #require(mic.onChunk)
    now = 102
    state.checkMicrophoneAudio()
    #expect(mic.starts == 1)
    now = 103
    state.checkMicrophoneAudio()
    #expect(mic.starts == 2 && mic.stops == 1 && state.live)
    now = 108
    old(Data([0, 0]))
    state.checkMicrophoneAudio()
    #expect(mic.starts == 2)
    now = 112
    state.checkMicrophoneAudio()
    #expect(!state.live && mic.starts == 2 && mic.stops == 2)
}


@MainActor @Test func levelCheckCancelsTheTapAndIgnoresOldCallbacks() async {
    let probe = InputLevelCheck()
    let mic = FakeMic()
    probe.start(device: 42, process: false, input: mic)
    let delayed = mic.onLevel
    #expect(mic.deviceID == 42 && mic.onChunk == nil)
    #expect(probe.running)
    probe.stop()
    probe.stop()
    delayed?(0.9)
    await Task.yield()
    #expect(mic.stops == 1 && !probe.running && probe.level == 0 && mic.onLevel == nil)
    mic.startError = MicFailure()
    probe.start(device: nil, process: false, input: mic)
    #expect(!probe.running && mic.onLevel == nil)
    let room = Array(repeating: 0.2, count: 25)
    #expect(InputLevelCheck.result(room: room, speech: []).contains("Too few"))
    #expect(InputLevelCheck.result(room: room, speech: room).contains("close"))
    #expect(InputLevelCheck.result(room: room, speech: Array(repeating: 0.5, count: 60)).contains("15 dB"))
}

@MainActor @Test func silentLocalInputWarnsWithoutChangingDevicesAndCanBeRestarted() throws {
    let mic = FakeMic()
    let state = watchState(mic)
    state.autoStartBrain = true
    state.preferredInput = .live
    var api = ProviderConnection.from(preset: try #require(ProviderPreset.named("custom")))
    api.baseUrl = "http://127.0.0.1:8081/v1"
    api.keyless = true
    state.connections = [api]
    state.activePlanner = .connection(connectionID: api.id, modelID: "local-vision")
    state.consent = Disclosure.Consent(accepted: Set(state.recipients(includeLive: true)))
    state.toggleVoice()
    defer { state.stop() }
    let old = try #require(mic.onChunk)
    for _ in 0..<150 { mic.emit(Data(count: 1920)) }
    state.checkMicrophoneAudio()
    #expect(state.silentLocalInput && state.live && mic.starts == 1)
    mic.emit(Data([1, 0]))
    state.checkMicrophoneAudio()
    #expect(!state.silentLocalInput)
    state.wire(state.session!)
    state.liveStarted = Date()
    state.session?.events.localSpeechReady()
    #expect(state.canRestartLocalInput)
    state.restartLocalInput()
    #expect(mic.starts == 2 && mic.stops == 1 && state.live && !state.liveMuted)
    old(Data(count: 288000))
    state.checkMicrophoneAudio()
    #expect(!state.silentLocalInput)
    state.toggleVoice()
    state.restartLocalInput()
    #expect(state.liveMuted && mic.starts == 2)
}
