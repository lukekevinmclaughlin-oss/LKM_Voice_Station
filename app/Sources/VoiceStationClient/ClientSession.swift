import AppKit
import Foundation
import VoiceStationCore

public struct SessionConfig {
    public var brainURL = URL(string: VoiceStation.defaultBrainURL)!
    /// Background (acting, pointer untouched) by default; Dry-run on request.
    public var mode: InputMode = .background
    public var driveConsent = false
    /// The owner token of the brain the app started (BrainProcess), proved
    /// (never sent) in session.create so that brain honors the user's Drive
    /// consent, confirmations and Live provider, and required back from it
    /// before anything else leaves the app. nil for any other brain: there
    /// the brain's own settings decide and this client can only be stricter.
    public var ownerToken: String?
    public var targetApp: String?
    /// `screen` (default): stream the whole display. `app`: Private mode.
    public var captureMode: CaptureMode = .defaultMode
    /// Ask before sending, deleting, paying or entering credentials. Off: ask
    /// only before quitting an app or closing a window or tab.
    public var confirmations = true
    /// How long the confirmation pill waits before answering no. The brain's
    /// countdown is a backstop (it keeps the request open longer); Settings
    /// picks this shorter one. 10 matches the old hard cap.
    public var confirmCountdown: Double = 10
    public var capture = CaptureOptions()
    /// Private mode with a target app: frames, element tables, AX answers and
    /// the reported frontmost app stay limited to that app.
    public var isPrivate: Bool { captureMode.guardsFrames(targetApp: targetApp) }
    public var captureEnabled = true
    /// Without an overlay (voice-station-client), confirmations are answered by this policy.
    public var autoConfirm: Bool? = nil
    public var staleMs: Double = 1500
    /// The companion flies to each pointer or element action. It flies
    /// alongside the action: the action never waits for it to land.
    public var flyToTargets = true
    /// Stop a running command when the user touches the mouse or keyboard.
    /// nil = by mode: on for drive and dry-run, off for background (the user
    /// keeps working while Voice Station acts inside another app; Esc twice still
    /// stops everything).
    public var interruptOnUserInput: Bool? = nil
    /// Guide never acts, so the user's own clicks (following the pointer)
    /// never stop it.
    public var interruptsOnInput: Bool { interruptOnUserInput ?? (mode != .background && mode != .guide) }
    /// How much pointer motion counts as a takeover (Settings > Safety).
    /// Applies in Drive and Dry-run; Background keeps Standard.
    public var pointerTolerance: PointerTolerance = .standard
    public var takeoverTolerance: PointerTolerance { pointerTolerance.effective(for: mode) }
    /// Live mode: play the agent's voice (brain -> client PCM). Off for voice-station-client.
    public var speakLive = false
    /// This client streams the microphone (the app). The command-line client
    /// streams none, so its overlay never shows Listening: Live sees the
    /// screen there but hears nothing (public #1182).
    public var sendsMicrophone = true
    /// Spoken `say` lines (Settings > Voice). nil = silent (voice-station-client default).
    public var speech: SpeechSettings?
    /// The OpenAI key for the optional cloud voice, read only when it is picked.
    public var speechKey: () -> String? = { nil }
    /// Push to talk's last speech path (OnDeviceSpeech.swift): nil = none
    /// (voice-station-client). The app passes Apple's on-device recognizer.
    public var onDeviceSpeech: OnDeviceRecognizer?
    /// The language Apple's on-device speech listens for.
    public var speechLocale: Locale = .current
    /// Install the listen-only takeover tap. Drive always installs it; only
    /// the app's `--self-test` (a dry run) turns it off, so the test never
    /// asks for Input Monitoring.
    public var inputTap = true
    /// With capture off: send a plain gray frame twice a second instead of
    /// the screen. Only the app's `--self-test` uses it, with the scripted
    /// Demo model (which never looks at the frame), so the test proves the
    /// brain and the session without recording anything.
    public var blankFrames = false
#if DEBUG
    /// The local benchmark uses synthetic frames only. Accept only the
    /// calibration phrase before sending a transcript to the owned service.
    public var benchmarkSpeech: ((String) -> Bool)?
#endif
    /// The model sees its own drawings in the frames (Settings > Drawings,
    /// on by default). Full-screen capture only: Private mode frames never
    /// hold the drawing layer.
    public var drawingsVisible = true
    /// How the client's microphone reaches the brain (`session.create`).
    /// nil preserves the default push-to-talk behavior (the app manages its own mic).
    public var listenMode: ListenMode? = nil
    /// Wake phrase when `listenMode == .wakePhrase`.
    public var wakePhrase: String? = nil
    /// Owner sessions only: bypass confirmation blockers when true.
    public var autoAllow: Bool? = nil
    /// Embedding host app identity (`host_app` in `session.create`).
    public var hostApp: HostAppInfo? = nil
    /// When true, own-process exclusions skip only Voice Station's overlay and
    /// drawing window IDs so an in-process host or sidecar can target its own windows.
    public var allowSelfTarget = false
    /// Core Audio input device ID for session-managed microphone streaming; nil = system default.
    public var micDeviceID: UInt32? = nil
    /// Factory for the session-managed microphone streamer (injectable in tests).
    public var micFactory: () -> any MicrophoneStreaming = { MicStreamer() }
    public init() {}
}

/// Where Guide showed something, in global points (for logs and tests).
public struct GuideMark: Equatable, Sendable {
    public var kind: String  // point | clear | a draw shape (box, circle, arrow, step, answer...)
    public var point: CGPoint?
    public var rect: CGRect?
    public var label: String?
    public init(kind: String, point: CGPoint? = nil, rect: CGRect? = nil, label: String? = nil) {
        self.kind = kind
        self.point = point
        self.rect = rect
        self.label = label
    }
}

/// What the UI (or voice-station-client) hears about. All callbacks run on the main queue.
public struct SessionEvents {
    public var log: (String) -> Void = { _ in }
    public var connected: (SessionCreated) -> Void = { _ in }
    public var disconnected: (String) -> Void = { _ in }
    public var label: (LabelUpdated) -> Void = { _ in }
    public var task: (TaskUpdated) -> Void = { _ in }
    public var clock: (ClockReport) -> Void = { _ in }
    public var say: (String) -> Void = { _ in }
    public var error: (ErrorEvent) -> Void = { _ in }
    public var commandDone: (WireCommand, ExecOutcome) -> Void = { _, _ in }
    public var safety: (SafetyEvent, Bool) -> Void = { _, _ in }  // (event, finished)
    public var frame: (CapturedFrame) -> Void = { _ in }
    public var liveState: (LiveState) -> Void = { _ in }
    public var liveTranscript: (LiveTranscript) -> Void = { _ in }
    /// Incomplete local captions stay on the Mac and never enter task history.
    public var localPreview: (String) -> Void = { _ in }
    /// Incomplete Guide text, never spoken, executed or committed to history.
    public var localReading: (String) -> Void = { _ in }
    public var localReplyDraft: (String) -> Void = { _ in }
    public var localPlaybackStarted: (String) -> Void = { _ in }
#if DEBUG
    package var localAnswerCompleted: () -> Void = {}
#endif
    public var localWatch: (String?) -> Void = { _ in }
    public var followingScreen: (Bool) -> Void = { _ in }
    public var localSpeechReady: () -> Void = {}
    public var localInputUnclear: (Bool) -> Void = { _ in }
    public var outputChanged: () -> Void = {}
    public var liveActivity: (LiveActivity) -> Void = { _ in }
    public var axQuery: (AXQuery, Int, Double) -> Void = { _, _, _ in }  // (query, elements, ms)
    /// A point or ink line was shown on the overlay.
    public var guide: (GuideMark) -> Void = { _ in }
    /// Optional confirmation handler (sidecar). When set, `confirm.request` is
    /// forwarded here instead of being auto-replied when no overlay is present.
    public var confirmRequest: ((ConfirmRequest) -> Void)? = nil
    /// The brain asked the host app's chat UI to run a prompt (`host.chat.delegate`).
    public var chatDelegate: (HostChatDelegate) -> Void = { _ in }
    /// The wake phrase triggered (`voice.wake`).
    public var voiceWake: (VoiceWake) -> Void = { _ in }
    /// A hands-free speech transcript arrived (`voice.transcript`).
    public var voiceTranscript: (VoiceTranscript) -> Void = { _ in }
    public init() {}
}

/// The client half of PROTOCOL.md: streams frames up, runs commands down,
/// acknowledges every line, NACKs on user input, releases held input on stop.
public final class ClientSession {
    public let config: SessionConfig
    /// Pill timeout, copied from `config` so Settings can change it on the
    /// session that is already open.
    public var confirmCountdown: Double
    /// Optional minimum spacing between desktop actions. Never sleep on the input queue.
    public var actionInterval: TimeInterval = 0
    private var lastAction: TimeInterval?
    private var pacing = false
    public var onEmergencyStop: (() -> Void)?
    public var onTakeover: (() -> Void)?
    /// Live voice playback, copied from `config` so turning spoken replies off
    /// in Settings silences the session that is already open.
    public var speakLive: Bool {
        didSet {
            if oldValue, !speakLive {
                voice.flush()
                if localRoute != nil { releaseSpeaker() }
            } else if !oldValue, speakLive, localRoute != nil {
                (speaker as? NeuralSpeech)?.prepareForSpeech()
            }
        }
    }
    public var events = SessionEvents()
    public let clock = SessionClock()
    public let executor: Executor
    public let connection: BrainConnection
    public let overlay: OverlayController?
    public private(set) var sessionID: String?
    public private(set) var busy = false
    public private(set) var stopped = false
    private var closed = false
    public private(set) var listenMode: ListenMode?
    public private(set) var wakePhrase: String?
    public private(set) var autoAllow: Bool?
    public private(set) var hostApp: HostAppInfo?
    /// Whether continuous listening (wake_phrase / open_mic / live) is enabled.
    public private(set) var continuousListeningEnabled = true
    public private(set) var continuousMicActive = false
    public private(set) var pttActive = false
    private var liveMicActive = false
    private var pttPreviousListenMode: ListenMode?
    private var mic: (any MicrophoneStreaming)?
    private let micLock = NSLock()
    private var micGeneration = 0
    private var micAudioSeq: UInt32 = 0
    private var planning = false
    private var takeoverPending = false
    var acceptsTakeover: Bool {
        config.interruptsOnInput && !takeoverPending && !stopped &&
            (planning || busy || !executor.held.isEmpty)
    }
    var capturer: ScreenCapturer?
    var tap: UserInputTap?
    let dispatchFrames: DispatchFrames
    private var captureEpoch = UUID()
    var frames: [UInt32: Mapping] = [:]
    var latest: Mapping?
    /// Runs dry-run commands. Internal so tests can read what it recorded.
    let simulation = Executor(mode: .dryRun)
    /// Changes on every stop. A command checks it on the executor queue right
    /// before it runs, and `halt` changes it before it waits on that queue,
    /// so a command still queued when the user stops never posts input.
    private var generation: UUID {
        get { generationLock.withLock { _generation } }
        set { generationLock.withLock { _generation = newValue } }
    }
    private var _generation = UUID()
    private let generationLock = NSLock()

    func backend(for command: WireCommand) -> Executor? {
        guard !stopped else { return nil }
        if command.mode == InputMode.dryRun.rawValue { return simulation }
        guard command.mode == config.mode.rawValue,
              config.mode != .drive || config.driveConsent else { return nil }
        return executor
    }

    var queue: [WireCommand] = []
    var inFlight: WireCommand?
    /// Input this session started and has not finished: a command queued or
    /// running, or a key or mouse button still held. Stop clears all of it.
    public var inputUnfinished: Bool { inFlight != nil || !queue.isEmpty || !executor.held.isEmpty }
    let work = DispatchQueue(label: "voice_station.exec")
    let axWork = DispatchQueue(label: "voice_station.ax")
    public private(set) var live: LiveState?
    private var localRoute: LocalLive?
    private var readingVersion = 0
    private func showReading(_ text: String) {
        readingVersion &+= 1
        let version = readingVersion
        events.localReading(text)
        if !text.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now()+5) { [weak self] in
                guard let self, self.readingVersion == version else { return }
                self.showReading("")
            }
        }
    }

    private var draftTaskID: String?
    private func endReplyDraft(delivering: Bool = false) {
        if !delivering { (speaker as? NeuralSpeech)?.discardReading() }
        guard draftTaskID != nil else { return }
        draftTaskID = nil
        showReading("")
        events.localReplyDraft("")
    }
    var labelPreview = LocalLabelPreview()

    /// Only shared, already redacted frames can be offered for text matching.
    /// The output is ink on this Mac, never a tool call or an input event.
    func previewLabel(_ text: String) {
        guard let route = localRoute, live?.provider == route.rawValue, !closed, !stopped,
              let overlay, overlay.model.confirm == nil, !overlay.model.previewing,
              config.captureEnabled, !config.blankFrames, framesHeld == nil else { labelPreview.cancel(); return }
        labelPreview.update(text, now: clock.now())
    }

    private(set) var followID: String?
    // One explicit two-minute grant. A question replaces the server token,
    // never the original deadline. Holds, mute and stop revoke both.
    private var followWindow: (id: UUID, until: Double)?
    private var followQuestion: String?
    private var followPaused = false
    private var resumeAfterAnswer = false
    private var following: Bool { followID != nil || followWindow != nil }
    var followClock: () -> Double = { ProcessInfo.processInfo.systemUptime }

    private func pauseForQuestion() {
        guard followWindow != nil else { setScreenFollowing(false); return }
        guard !followPaused else { return }
        followPaused = true
        followID = nil
        showReading("")
        stopSpeaking()
        var update = SessionConfigUpdate()
        update.follow_screen = ""
        if !closed { send(EventType.sessionConfig, update) }
    }

    private func afterQuestion() {
        guard let window = followWindow, followPaused, resumeAfterAnswer, !planning else { return }
        guard followClock() < window.until, canFollow else {
            setScreenFollowing(false)
            return
        }
        followPaused = false
        resumeAfterAnswer = false
        subscribeToChanges()
    }

    private var canFollow: Bool {
        guard config.mode == .guide, hasWatchSource, !localMuted, let route = localRoute,
              live?.provider == route.rawValue, brainVerified, !closed, !stopped, !planning,
              !inputUnfinished, !takeoverPending, framesHeld == nil, lastCaptureFailure == nil,
              overlay?.model.confirm == nil else { return false }
        return true
    }

    private func subscribeToChanges() {
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        followID = id
        var update = SessionConfigUpdate()
        update.follow_screen = id
        send(EventType.sessionConfig, update)
    }

    @discardableResult
    public func resetLocalConversation() -> Bool {
        guard config.mode == .guide, let route = localRoute, live?.provider == route.rawValue,
              !planning, !inputUnfinished, !closed, !stopped, !takeoverPending,
              overlay?.model.confirm == nil else { return false }
        dismissLocalPreview()
        stopSpeaking()
        (speaker as? NeuralSpeech)?.clearRecentSpeech()
        endReplyDraft()
        dictation?.reset()
        if !localMuted { dictation?.prepare() }
        showReading("")
        var update = SessionConfigUpdate()
        update.reset_guide = true
        send(EventType.sessionConfig, update)
        return true
    }

    public func setScreenFollowing(_ enabled: Bool, throughQuestions: Bool = false) {
        if enabled {
            guard !following, canFollow else { return }
            stopSpeaking()
            labelPreview.cancel()
            let grant = UUID()
            if throughQuestions { followWindow = (grant, followClock() + 120) }
            subscribeToChanges()
            let token = followID
            DispatchQueue.main.asyncAfter(deadline: .now()+120) { [weak self] in
                guard let self, self.followID == token || self.followWindow?.id == grant else { return }
                self.setScreenFollowing(false)
            }
        } else {
            guard following else { return }
            let active = followID != nil
            followWindow = nil
            followQuestion = nil
            followPaused = false
            resumeAfterAnswer = false
            followID = nil
            if active {
                stopSpeaking()
                var update = SessionConfigUpdate()
                update.follow_screen = ""
                if !closed { send(EventType.sessionConfig, update) }
            }
        }
        showReading("")
        events.followingScreen(enabled)
    }

    public func dismissLocalPreview() {
        setScreenFollowing(false)
        labelPreview.cancel()
    }

    private var hasWatchSource: Bool {
#if DEBUG
        if config.benchmarkSpeech != nil && config.ownerToken != nil && config.targetApp == nil
            && !config.captureEnabled && !config.inputTap { return true }
#endif
        return config.captureEnabled && !config.blankFrames
    }

    /// An explicit local visual notification is inert, even if the label
    /// contains words that happen to name an action.
    private func localWatchRequest(_ text: String) -> Bool {
        let words = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if config.mode == .guide, localRoute != nil {
            if ["follow screen changes", "follow my screen", "keep describing screen changes",
                "describe changes as they happen"].contains(words) {
                setScreenFollowing(true)
                if followID == nil { events.log("Screen follow needs an idle Local Live Guide with screen sharing and the mic on.") }
                return true
            }
            if ["stop following", "stop following my screen", "stop describing changes",
                "stop", "cancel", "never mind", "nevermind"].contains(words) {
                setScreenFollowing(false)
                if words.hasPrefix("stop ") { return true }
            } else if LocalLabelPreview.watchTarget(text) != nil {
                setScreenFollowing(false)
            } else {
                pauseForQuestion()
            }
        }
        if labelPreview.watching {
            labelPreview.cancel()
            if ["stop watching", "cancel watch", "stop watching the screen"].contains(words) { return true }
        }
        guard let route = localRoute, live?.provider == route.rawValue, config.mode == .guide,
              hasWatchSource, !closed, !stopped, !planning, !inputUnfinished,
              framesHeld == nil, lastCaptureFailure == nil, let overlay, overlay.model.confirm == nil,
              !overlay.model.previewing, let name = LocalLabelPreview.watchTarget(text) else { return false }
        labelPreview.watch(name, now: clock.now()) { [weak self] outcome in
            guard let self else { return }
            self.events.localWatch(nil)
            guard !self.closed, !self.stopped, self.localRoute == route else { return }
            switch outcome {
            case .found: self.say("I can see “\(name)” now.")
            case .expired: self.say("I didn’t spot “\(name)” in 45 seconds.")
            case .cancelled: break
            }
        }
        events.localWatch(name)
        return true
    }

    func offerLabelFrame(_ frame: CapturedFrame) {
        guard localRoute != nil, overlay != nil else { return }
        let map = frame.mapping
        labelPreview.offer(frame, now: clock.now) { [weak self] rect in
            guard let self, self.localRoute != nil, !self.closed, !self.stopped,
                  self.framesHeld == nil, self.lastCaptureFailure == nil,
                  let model = self.overlay?.model, model.confirm == nil, !model.previewing else { return nil }
            if self.config.isPrivate && self.capturer?.bound == nil { return nil }
            let clip = self.inkClip(map)
            if let clip, !clip.contains(where: { $0.contains(CGPoint(x: rect.midX, y: rect.midY)) }) { return nil }
            return (model, .init(shape: "highlight", rect: rect, color: Theme.Palette.canopy,
                                 until: BuddyModel.now + 1.65, clip: clip, fade: 0.35))
        }
    }
    private var dictation: LocalDictation?
#if DEBUG
    package var detectingSpeech: Bool { dictation?.detectingSpeech == true }
    package var guideReadCount: Int? { dictation?.guideTranscriber == nil ? nil : dictation?.fullGuideReads }
#endif
    private var localMuted = false
    private var echoUntil: TimeInterval = 0
    private var suppressingMic = false
    private var lastLocalPCM: TimeInterval?
    private var replyDetector = LocalUtterance(fast: true)
    public var headphoneOutput: LocalOutput?
    var currentOutput: () -> LocalOutput? = LocalOutput.current
    var playbackActive: Bool { (speaker as? LocalReplySpeaker)?.isSpeaking == true }
    /// Whether the app's microphone is capturing right now (push to talk
    /// held, or Live on). The app owns the microphone, so it answers; nil
    /// counts Live alone. Read on the main thread, where brain events land.
    public var microphoneOpen: (() -> Bool)?
    lazy var voice = VoicePlayer()
    var lastState: ClientState?
    var lastFocus: (role: String, title: String, context: String)?
    var lastFocusAfter: String?  // the last command run when `lastFocus` was read
    var lastRanCmd: String?  // cmd_id of the last command this client finished
    var seenCmds = SeenCommands()  // each cmd_id runs once per session
    var readingFocus = false
    var stateTimer: Timer?
    /// The brain answered session.created and, for the brain the app
    /// started, proved it holds the owner token. Until then nothing leaves
    /// this client but session.create, and nothing the brain sends runs.
    var brainVerified = false
    /// The owner proof the brain must send back (nil: no owner token, any brain).
    var expectedBrainProof: String?
    /// Events, frames, audio and state may go to the brain, and its events
    /// run. With an owner token only once the brain proved it; a brain the
    /// user chose (no token) as before, though capture still waits for
    /// session.created.
    var mayTalk: Bool { brainVerified || config.ownerToken == nil }

    /// Speaks `say` lines; nil = silent. Replaceable (tests use a fake).
    public var speaker: SpeechEngine?

    /// For a drawing at a point: the window under it (the drawing follows it)
    /// and the password fields of the app to check (frames only). Tests
    /// replace it so they never read the real screen.
    public var drawLookup: (_ at: CGPoint, _ pid: pid_t?, _ window: Bool) -> (window: (id: UInt32, origin: CGPoint, pid: pid_t)?, fields: [CGRect])

    public init(config: SessionConfig, overlay: OverlayController? = nil) {
        self.config = config
        confirmCountdown = config.confirmCountdown
        speakLive = config.speakLive
        listenMode = config.listenMode
        wakePhrase = config.wakePhrase
        autoAllow = config.autoAllow
        hostApp = config.hostApp
        self.overlay = overlay
        let allowSelf = config.allowSelfTarget
        drawLookup = { p, pid, window in
            let win = window ? DrawOverlayController.window(at: p, allowSelfTarget: allowSelf) : nil
            let owner = pid ?? win?.pid
            return (win, owner.map { SecureFields.rects(pid: $0) } ?? [])
        }
        executor = Executor(mode: config.mode, targetApp: config.targetApp, clock: clock)
        executor.allowSelfTarget = config.allowSelfTarget
        executor.restrictClicksToTarget = config.captureMode.restrictsClicks(targetApp: config.targetApp)
        simulation.targetApp = config.targetApp  // element commands check the target even in dry-run
        simulation.allowSelfTarget = config.allowSelfTarget
        connection = BrainConnection(url: config.brainURL)
        dispatchFrames = DispatchFrames(staleMs: config.staleMs)
        let browser: () -> URL? = { [weak self] in
            guard let self, let target = self.config.targetApp else { return nil }
            let bound = self.capturer?.bound
            guard !self.config.isPrivate || bound != nil,
                  let bundle = AXSearch.app(target: target, bound: bound, allowSelfTarget: self.config.allowSelfTarget)?.bundleURL?.standardizedFileURL else { return nil }
            // Only an app registered for both web schemes, never an arbitrary URL handler.
            for scheme in ["https", "http"] {
                guard let sample = URL(string: "\(scheme)://example.com"),
                      NSWorkspace.shared.urlsForApplications(toOpen: sample).contains(where: { $0.standardizedFileURL == bundle })
                else { return nil }
            }
            return bundle
        }
        executor.targetBrowser = browser
        // Private Drive types only while the app capture is bound to is in front.
        executor.boundTarget = { [weak self] in
            guard let self, self.config.isPrivate else { return nil }
            return self.capturer?.bound
        }
        simulation.targetBrowser = browser
        if let s = config.speech { setSpeech(s, key: config.speechKey) }
    }

    /// Swap the voice (Settings > Voice changed): stops the old one first.
    public func setSpeech(_ settings: SpeechSettings?, key: () -> String?) {
        releaseSpeaker()
        speaker = settings.flatMap { Speech.make($0, openAIKey: key) }
        if speakLive, localRoute != nil { (speaker as? NeuralSpeech)?.prepareForSpeech() }
        if let cloud = speaker as? OpenAISpeech {
            cloud.onError = { [weak self] m in DispatchQueue.main.async { self?.events.log(m) } }
        }
    }

    /// Silence now (talk shortcut, Esc). Queued lines are dropped too.
    public func stopSpeaking() { speaker?.stop() }

    private func releaseSpeaker() {
        if let neural = speaker as? NeuralSpeech { neural.releaseSpeech() }
        else { stopSpeaking() }
    }

    /// One Esc: stop talking and wipe the drawings (the brain hears it).
    /// Esc twice still stops everything.
    func escapePressed() {
        stopSpeaking()
        dismissLocalPreview()
        overlay?.model.clearInk()
        overlay?.drawing.store.clear(byUser: true)
    }

    /// What this client tells the brain it can do.
    var capabilities: [String] {
        var c = VoiceStation.capabilities
        if overlay != nil {
            c.append("draw")
            if config.drawingsVisible && config.captureMode == .screen && !config.isPrivate { c.append("draw.visible") }
        }
        return c
    }

    // MARK: - Lifecycle

    public func start() {
        KeyboardLayout.shared.warmUp()
        connection.onOpen = { [weak self] in self?.opened() }
        connection.onEvent = { [weak self] in self?.handle($0) }
        connection.onMedia = { [weak self] m in
            guard let self, self.mayTalk, m.kind == .voice, self.speakLive, !self.stopped else { return }
            self.voice.play(m.payload)
        }
        connection.onClose = { [weak self] why in
            self?.events.disconnected(why)
            self?.close()
        }
        // Connect only after the takeover tap is installed in drive mode.
        if config.inputTap || config.mode == .drive {
            let t = UserInputTap(clock: clock)
            t.tolerance = config.takeoverTolerance
            t.agentBusy = { [weak self] in self?.acceptsTakeover ?? false }
            t.onDecision = { [weak self] d, _ in
                DispatchQueue.main.async { self?.userInput(d) }
            }
            t.onEscape = { [weak self] in
                DispatchQueue.main.async { self?.escapePressed() }
            }
            if !t.start() {
                if config.mode == .drive {
                    events.disconnected("Drive requires Input Monitoring")
                    return
                }
                events.log("input tap unavailable; user takeover detection is off")
            }
            tap = t
        } else {
            events.log("input tap off for this session")
        }
        connection.connect()
        overlay?.model.onStop = { [weak self] in self?.userStop() }
        overlay?.model.onLog = { [weak self] line in self?.events.log(line) }
        overlay?.model.onConfirm = { [weak self] id, ok in
            self?.send(EventType.confirmReply, ConfirmReply(confirmID: id, approved: ok))
        }
        overlay?.drawing.store.onEvent = { [weak self] e in
            guard let self, !self.stopped else { return }
            self.send(EventType.drawEvent, e)
        }
        installCrashRelease()
    }

    public func close() {
        closed = true
        if localRoute == nil { releaseSpeaker() }
        finishLocalLive()
        stopped = true
        stopSessionMicrophone(flush: false)
        continuousMicActive = false
        liveMicActive = false
        pttActive = false
        pttPreviousListenMode = nil
        connection.onEvent = nil
        connection.onOpen = nil
        connection.onClose = nil
        halt(nack: nil)
        appObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        appObservers.removeAll()
        capturing = true  // no more retries
        captureEpoch = UUID()
        capturer?.stop()
        // Electron apps and browsers asked for their accessibility tree go
        // back as they were: here, not on a capture restart inside the session.
        if capturer != nil { SecureFieldMask.restoreManualAccessibility() }
        tap?.stop()
        stateTimer?.invalidate()
        blankTimer?.invalidate()
        connection.close()
    }

    func opened() {
        let displays = Displays.all().map(Displays.info)
        let create = SessionCreate(displays: displays, mode: config.mode, inputBackend: executor.inputBackend, targetApp: config.targetApp,
                                   capture: config.captureMode, confirmations: config.confirmations, capabilities: capabilities,
                                   listenMode: listenMode, wakePhrase: wakePhrase, autoAllow: autoAllow, hostApp: hostApp)
        var data = (try? JSONValue.from(create)) ?? [:]
        if case .object(var o) = data {
            o["drive_consent"] = .bool(config.driveConsent)
            if let token = config.ownerToken {
                // Prove the token without sending it, and ask the brain to prove it too.
                let nonce = BrainLaunch.newOwnerToken()
                o["owner_nonce"] = .string(nonce)
                o["owner_proof"] = .string(BrainLaunch.ownerProof(token: token, role: .app, nonce: nonce))
                expectedBrainProof = BrainLaunch.ownerProof(token: token, role: .brain, nonce: nonce)
            }
            data = .object(o)
        }
        connection.send(Envelope(type: EventType.sessionCreate, ts: clock.now(), data: data))
        events.log("connected to brain, mode \(config.mode.rawValue)")
        // A listener that never answers session.created gets nothing either;
        // the session ends instead of waiting forever.
        DispatchQueue.main.asyncAfter(deadline: .now() + createdTimeout) { [weak self] in
            guard let self, !self.brainVerified, !self.stopped else { return }
            self.events.log("no session.created in time; closing")
            self.events.disconnected(Self.noAnswer)
            self.close()
        }
    }

    /// How long the brain has to answer session.create.
    var createdTimeout: Double = 10
    public static let noAnswer = "The brain did not answer in time, so nothing was sent to it."

    /// session.created arrived. The brain the app started must prove it holds
    /// the owner token first; anything else listening on its port gets no
    /// frame, no state and no input.
    func created(_ c: SessionCreated) -> Bool {
        if let expected = expectedBrainProof {
            guard let proof = c.owner_proof, BrainLaunch.proofsMatch(proof, expected) else {
                events.log("brain did not prove it is the one this app started; closing")
                overlay?.model.showError("Another program answered as the brain")
                events.disconnected(Self.unverifiedBrain)
                close()
                return false
            }
        }
        brainVerified = true
        if config.captureEnabled {
            startCapture()
        } else if config.blankFrames {
            startBlankFrames()
        }
        stateTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.publishState() }
        syncContinuousMicrophone()
        return true
    }

    public static let unverifiedBrain = "Another program is answering on the brain's port and could not prove it is the brain Voice Station started. Nothing was sent to it."

    /// A capturer for this session. A restart (Private mode retry) continues
    /// the numbering: the brain refuses a frame whose seq is not above the
    /// last one it has.
    func newCapturer() -> ScreenCapturer {
        let epoch = UUID()
        captureEpoch = epoch
        if lastFrameSeq > 0 {
            dispatchFrames.suspend()
            dismissLocalPreview()
        }
        let c = ScreenCapturer(options: configCapture(), clock: clock) { [weak self] f in
            DispatchQueue.main.async {
                guard let self, self.captureEpoch == epoch, !self.closed else { return }
                self.noteScreenFrame()
                self.sendFrame(f)
            }
        }
        c.seq = max(c.seq, lastFrameSeq)
        return c
    }

    func startCapture() {
        let c = newCapturer()
        c.onLog = { [weak self] m in DispatchQueue.main.async { self?.events.log(m) } }
        c.onHold = { [weak self, weak c] why, since in
            DispatchQueue.main.async {
                guard let self, let c, self.capturer === c, !self.closed else { return }
                self.heldFrames(why, since: since)
            }
        }
        c.onError = { [weak self, weak c] e in
            DispatchQueue.main.async {
                guard let c, self?.capturer === c, self?.closed == false else { return }
                self?.dispatchFrames.suspend()
                self?.endReplyDraft()
                self?.events.log(e)
                self?.dismissLocalPreview()
                if e.contains("target app exited") { self?.capturing = false }
                if e == ScreenCapturer.needsAccessibility {
                    self?.overlay?.model.showError("Allow Accessibility to share the screen")
                    self?.events.error(ErrorEvent(code: "accessibility", message: e))
                }
            }
        }
        capturer = c
        capturing = true
        Task {
            do { try await c.start() } catch {
                await MainActor.run {
                    self.captureStartFailed(c, error: error, permitted: ScreenCapturer.hasPermission)
                }
            }
        }
        watchTargetApp()
    }

    private var lastCaptureFailure: String?

    /// The socket can be healthy even when capture never produced a frame.
    /// Keep system error text and private app names out of the overlay.
    func captureStartFailed(_ source: ScreenCapturer, error: Error, permitted: Bool) {
        guard capturer === source, !source.stopped else { return }
        capturing = false
        let cause = error as NSError
        let message: String
        if !permitted {
            message = "Check Screen Recording permission"
        } else if cause.domain == "Voice Station", cause.code == 2 {
            message = source.options.targetApp == nil ? "Choose an app to share" : "Show the shared app's window"
        } else {
            message = "Screen capture failed. Try reconnecting."
        }
        events.log("capture failed: \(cause.domain) (\(cause.code))")
        // Launching any app can trigger a retry in Private mode.
        guard lastCaptureFailure != message else { return }
        lastCaptureFailure = message
        dismissLocalPreview()
        overlay?.model.showError(message)
        events.error(ErrorEvent(code: "capture_start", message: message))
    }

    /// False when target-app capture refused (app not on screen yet) or the
    /// bound process exited.
    var capturing = false
    var appObservers: [NSObjectProtocol] = []

    /// Private mode: when the target app launches (or relaunches) after the
    /// session started, or the user switches Space, try capture again. Each
    /// start() binds to the new process instance (pid + start time) from scratch.
    func watchTargetApp() {
        guard config.isPrivate, appObservers.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter
        let retry: (Notification) -> Void = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard let self, self.connection.isOpen, !self.capturing else { return }
                self.capturer?.stop()
                self.events.log("capture: retrying target app")
                self.startCapture()
            }
        }
        appObservers = [
            ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main, using: retry),
            ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: retry),
        ]
    }

    func configCapture() -> CaptureOptions {
        var o = config.capture
        if o.targetApp == nil { o.targetApp = config.targetApp }
        o.mode = config.captureMode
        o.allowSelfTarget = config.allowSelfTarget
        // Screen mode: the display the user is working on (the pointer's).
        if o.mode == .screen, let d = Displays.containing(Displays.pointer) { o.displayID = d.id }
        return o
    }

    // MARK: - Outgoing

    func send<T: Encodable>(_ type: String, _ payload: T) {
        guard mayTalk, let data = try? JSONValue.from(payload) else { return }
        connection.send(Envelope(type: type, session: sessionID, ts: clock.now(), data: data))
    }

    public func resumeInput() {
        stopped = false
        tap?.resetKillSwitch()
    }

    /// `replay: true` (History's replay) asks the brain to start it as a
    /// model task: the title may be model text, so it is never remembered.
    public func sendText(_ text: String, replay: Bool = false, steer: Bool = false) {
        if localRoute != nil {
            endReplyDraft()
            dictation?.reset()
            stopSpeaking()
            if !replay && !steer && localWatchRequest(text) { return }
            if replay || steer { setScreenFollowing(false) } else { pauseForQuestion() }
            if labelPreview.watching { labelPreview.cancel() }
            previewLabel(replay ? "" : text)
        }
        resumeInput()
        send(EventType.inputTextAppend, InputTextAppend(text: text, replay: replay ? true : nil, steer: steer && !replay ? true : nil))
    }

    public func sendAudio(_ chunk: Data, seq: UInt32) {
        guard mayTalk else { return }
        talk.keep(chunk)
        connection.send(media: MediaFrame(kind: .pcm16, ts: clock.now(), seq: seq, payload: chunk))
    }

    /// This push to talk's audio, kept on this Mac only for the on-device
    /// fallback; replaced by the next push to talk. The microphone's thread
    /// appends while the main thread starts, ends and takes it: one lock.
    final class TalkAudio: @unchecked Sendable {
        private let lock = NSLock()
        private var pcm = Data()
        private var keeping = false

        func begin(keeping on: Bool) { lock.withLock { pcm = Data(); keeping = on } }
        func end() { lock.withLock { keeping = false } }
        func keep(_ chunk: Data) {
            lock.withLock {
                if keeping, pcm.count + chunk.count <= SpeechFallback.maxBytes { pcm.append(chunk) }
            }
        }
        /// The recording, emptied: used once.
        func take() -> Data { lock.withLock { defer { pcm = Data() }; return pcm } }
        var copy: Data { lock.withLock { pcm } }
    }

    let talk = TalkAudio()
    /// The kept recording (tests).
    var talkPCM: Data { talk.copy }
    var saidOnDeviceNotice = false

    /// The brain could not transcribe this recording (`speech_fallback`):
    /// Apple's on-device speech tries the copy kept on this Mac. The text goes
    /// to the brain like a typed request; when nothing on this Mac can
    /// transcribe it, the brain's message (which says what to set up) shows.
    func transcribeOnDevice(_ pcm: Data, after e: ErrorEvent) async {
        let recognizer = config.onDeviceSpeech
        let locale = config.speechLocale
        let choice = await SpeechFallback.choose(brainAsked: e.speech_fallback == true, recognizer: recognizer,
                                                 locale: locale, hasAudio: !pcm.isEmpty)
        var text: String?
        if choice == .appleOnDevice, let recognizer {
            text = try? await recognizer.transcribe(pcm, locale: locale)
        }
        let heard = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        await MainActor.run { self.finishOnDevice(heard, after: e) }
    }

    func finishOnDevice(_ text: String, after e: ErrorEvent) {
        guard !text.isEmpty else {
            overlay?.model.showError(CompanionNotice.error(code: e.code, message: e.message).short)
            events.error(e)
            return
        }
        events.log("push to talk: transcribed with Apple's on-device speech (\(e.message))")
        if saidOnDeviceNotice {
            overlay?.model.transcript(text)
        } else {
            saidOnDeviceNotice = true
            overlay?.model.say(SpeechFallback.notice)
        }
        resumeInput()
        send(EventType.inputTextAppend, InputTextAppend(text: text, spoken: true))
    }

    /// Push to talk pressed (not Live, which streams continuously).
    public func beginTalk() {
        talk.begin(keeping: config.onDeviceSpeech != nil)
    }

    /// Push to talk released. Carries the pointer at that moment, so a spoken
    /// "click" (an instant command) lands where the user points. Typed text
    /// carries none: the pointer is then on the popover, not on the app.
    public func endAudio() {
        talk.end()
        let p = Displays.pointer
        send(EventType.inputAudioEnd, ["pointer": ClientState.Point(x: Double(p.x).rounded(), y: Double(p.y).rounded())])
    }

    /// Update hands-free settings of an open session (`session.config`).
    public func sendSessionConfig(listenMode: ListenMode? = nil, wakePhrase: String? = nil,
                                  autoAllow: Bool? = nil, hostApp: HostAppInfo? = nil) {
        if let listenMode { self.listenMode = listenMode }
        if let wakePhrase { self.wakePhrase = wakePhrase }
        if let autoAllow { self.autoAllow = autoAllow }
        if let hostApp { self.hostApp = hostApp }
        let update = SessionConfigUpdate(listenMode: listenMode, wakePhrase: wakePhrase,
                                         autoAllow: autoAllow, hostApp: hostApp)
        guard !update.isEmpty else { return }
        send(EventType.sessionConfig, update)
        if listenMode != nil && !pttActive { syncContinuousMicrophone() }
    }

    /// Reply to a `host.chat.delegate` request (`host.chat.result`).
    public func sendChatResult(callID: String, ok: Bool, reply: String? = nil, error: String? = nil) {
        sendChatResult(HostChatResult(callID: callID, ok: ok, reply: reply, error: error))
    }

    public func sendChatResult(_ result: HostChatResult) {
        send(EventType.hostChatResult, result)
    }

    /// Reply to a pending `confirm.request` (`confirm.reply`).
    public func sendConfirmReply(id: String, approved: Bool) {
        send(EventType.confirmReply, ConfirmReply(confirmID: id, approved: approved))
    }

    // MARK: - Session-managed microphone (hands-free & push-to-talk)

    /// Enable continuous microphone streaming when `listenMode` is `wake_phrase`,
    /// `open_mic` or active `live`. Returns true when streaming or armed to start
    /// once `session.created` arrives.
    @discardableResult
    public func startContinuousListening() -> Bool {
        continuousListeningEnabled = true
        guard !closed else { return false }
        if !brainVerified { return true }
        return syncContinuousMicrophone()
    }

    /// Stop continuous microphone streaming (does not end a manual PTT hold).
    public func stopContinuousListening() {
        continuousListeningEnabled = false
        if continuousMicActive || liveMicActive {
            continuousMicActive = false
            liveMicActive = false
            stopSessionMicrophone(flush: false)
            overlay?.model.setMicLevel(0)
            if !busy { overlay?.model.set(state: .idle) }
        }
    }

    /// Begin a push-to-talk hold. When currently in a hands-free mode
    /// (`wake_phrase` or `open_mic`), temporarily switches the brain to
    /// `push_to_talk` via `session.config`, streams PCM, and `endPushToTalk()`
    /// sends `input.audio.end` before restoring the previous mode.
    @discardableResult
    public func beginPushToTalk() -> Bool {
        guard !closed, config.sendsMicrophone else { return false }
        if pttActive { return true }
        stopSpeaking()
        resumeInput()
        if continuousMicActive || liveMicActive {
            continuousMicActive = false
            liveMicActive = false
            stopSessionMicrophone(flush: false)
        }
        let previous = listenMode
        if let previous, previous.streamsContinuously {
            pttPreviousListenMode = previous
            listenMode = .pushToTalk
            send(EventType.sessionConfig, SessionConfigUpdate(listenMode: .pushToTalk))
        } else {
            pttPreviousListenMode = nil
        }
        beginTalk()
        guard startSessionMicrophone() else {
            talk.end()
            if let restore = pttPreviousListenMode {
                pttPreviousListenMode = nil
                listenMode = restore
                send(EventType.sessionConfig, SessionConfigUpdate(listenMode: restore))
                syncContinuousMicrophone()
            }
            return false
        }
        pttActive = true
        overlay?.model.set(state: .listening)
        return true
    }

    /// Release a push-to-talk hold: flush audio, send `input.audio.end`, and
    /// restore the previous hands-free listen mode if one was active.
    public func endPushToTalk() {
        guard pttActive else { return }
        pttActive = false
        stopSessionMicrophone(flush: true)
        overlay?.model.setMicLevel(0)
        endAudio()
        overlay?.model.set(state: .thinking)
        if let previous = pttPreviousListenMode {
            pttPreviousListenMode = nil
            listenMode = previous
            send(EventType.sessionConfig, SessionConfigUpdate(listenMode: previous))
            syncContinuousMicrophone()
        }
    }

    @discardableResult
    func syncContinuousMicrophone() -> Bool {
        guard !pttActive else { return true }
        let wantContinuous = brainVerified && !closed && config.sendsMicrophone && continuousListeningEnabled
            && listenMode?.streamsContinuously == true
        let wantLive = brainVerified && !closed && config.sendsMicrophone && continuousListeningEnabled
            && listenMode == .live && live?.on == true
        if wantContinuous {
            if continuousMicActive { return true }
            if liveMicActive {
                liveMicActive = false
                continuousMicActive = true
                return true
            }
            guard startSessionMicrophone() else { return false }
            continuousMicActive = true
            if !busy { overlay?.model.set(state: .listening) }
            return true
        }
        if wantLive {
            if liveMicActive { return true }
            if continuousMicActive {
                continuousMicActive = false
                liveMicActive = true
                return true
            }
            guard startSessionMicrophone() else { return false }
            liveMicActive = true
            if !busy { overlay?.model.set(state: .listening) }
            return true
        }
        if continuousMicActive || liveMicActive {
            continuousMicActive = false
            liveMicActive = false
            stopSessionMicrophone(flush: false)
            overlay?.model.setMicLevel(0)
        }
        return false
    }

    private func startSessionMicrophone() -> Bool {
        let streamer = mic ?? config.micFactory()
        mic = streamer
        streamer.deviceID = config.micDeviceID
        let gen: Int = micLock.withLock {
            micGeneration &+= 1
            return micGeneration
        }
        streamer.onLevel = { [weak self] lv in
            DispatchQueue.main.async {
                guard let self else { return }
                let current = self.micLock.withLock { self.micGeneration }
                guard current == gen else { return }
                self.overlay?.model.setMicLevel(lv)
            }
        }
        streamer.onChunk = { [weak self] chunk in
            guard let self else { return }
            let seq: UInt32? = self.micLock.withLock {
                guard self.micGeneration == gen else { return nil }
                self.micAudioSeq &+= 1
                return self.micAudioSeq
            }
            guard let seq else { return }
            self.sendAudio(chunk, seq: seq)
        }
        do {
            try streamer.start()
            return true
        } catch {
            micLock.withLock { micGeneration &+= 1 }
            streamer.onChunk = nil
            streamer.onLevel = nil
            let msg = "Microphone unavailable: \(error.localizedDescription)"
            events.log(msg)
            overlay?.model.showError("Microphone unavailable")
            events.error(ErrorEvent(code: "microphone", message: msg))
            return false
        }
    }

    private func stopSessionMicrophone(flush: Bool) {
        guard let streamer = mic else { return }
        if flush {
            // Let MicStreamer.stop() deliver any buffered tail chunk before detaching.
            streamer.stop()
            micLock.withLock { micGeneration &+= 1 }
            streamer.onChunk = nil
            streamer.onLevel = nil
        } else {
            micLock.withLock { micGeneration &+= 1 }
            streamer.onChunk = nil
            streamer.onLevel = nil
            streamer.stop()
        }
    }

    public func taskAction(_ type: String, id: String) { send(type, ["task_id": id]) }

    /// Planner context from the local memory ("" clears it on the brain).
    public func setMemory(_ text: String, instructions: String? = nil) {
        var payload = ["text": text.prefixScalars(WireLimits.memoryChars)]
        if let instructions { payload["instructions"] = instructions.prefixScalars(WireLimits.memoryChars) }
        send(EventType.memorySet, payload)
    }

    /// Ask the brain to type `text` into the focused field. It runs as a
    /// `type` command through the safety gate in the session's mode, and
    /// comes back down as a normal command. False when there is nothing to type.
    @discardableResult
    public func insertAnswer(_ text: String) -> Bool {
        guard let t = AnswerText.forInsert(text) else { return false }
        resumeInput()
        insertPending = true
        send(EventType.answerInsert, ["text": t])
        return true
    }

    /// Set while an Insert waits for its `type` line (the brain refuses an
    /// Insert while anything else runs, so the next `type` is the Insert's).
    var insertPending = false

    /// Tests replace this; the app asks macOS which app is frontmost.
    var targetFrontmostCheck: (() -> Bool)?

    func targetFrontmost() -> Bool {
        if let check = targetFrontmostCheck { return check() }
        guard let t = config.targetApp, let pid = Apps.find(t)?.processIdentifier else { return false }
        return Apps.frontmost?.processIdentifier == pid
    }

    /// Private mode: Insert types only into the shared app. Background mode
    /// already types into that app's process alone; Drive types into the
    /// frontmost app, so there the shared app must be frontmost. Nil = allowed.
    static func insertRefusal(mode: InputMode, targetApp: String?, targetFrontmost: Bool) -> String? {
        guard let app = targetApp, !app.isEmpty, mode == .drive, !targetFrontmost else { return nil }
        return "off_target_app: Private mode inserts only into \(app); switch to it and try again"
    }

    /// Start the always-on live session (voice + screen). Audio then goes to
    /// the live model continuously via `sendAudio`; no `endAudio` needed.
    public func startLive(provider: String? = nil, responsive: Bool = false) {
        if let provider, let route = LocalLive(rawValue: provider) {
            guard BrainLaunch.localEndpoint(config.brainURL.absoluteString) != nil, config.ownerToken != nil else {
                events.liveState(LiveState(on: false, provider: provider, fps: nil,
                                           error: "Local Live requires the built-in service on this Mac."))
                return
            }
            localRoute = route
            if speakLive { (speaker as? NeuralSpeech)?.prepareForSpeech() }
            if route == .device, let recognizer = config.onDeviceSpeech {
                let input = LocalDictation(recognizer, locale: config.speechLocale, fast: responsive)
                input.useGuideTranscriber = config.mode == .guide
                input.prepared = { [weak self, weak input] in
                    guard let self, self.dictation === input, self.live?.provider == route.rawValue,
                          !self.localMuted, !self.closed, !self.stopped else { return }
                    self.events.localSpeechReady()
                }
                input.unclearInput = { [weak self, weak input] unclear in
                    guard let self, self.dictation === input, !self.closed else { return }
                    self.events.localInputUnclear(unclear)
                }
                input.abandonPreview = { [weak self, weak input] in
                    guard let self, self.dictation === input else { return }
                    self.dismissLocalPreview()
                }
                input.preview = { [weak self, weak input] text in
                    guard let self, self.dictation === input, !self.closed else { return }
                    if !text.isEmpty {
                        self.pauseForQuestion()
                        self.endReplyDraft()
                    }
                    self.events.localPreview(text)
                    if !self.localMuted, !text.isEmpty { self.previewLabel(text) }
                    // Stop outstanding actions on the first recognized word of
                    // a correction. Only a final transcript may issue a task.
                    if !self.localMuted, self.live?.provider == route.rawValue, self.acceptsTakeover,
                       self.overlay?.model.confirm == nil, text.contains(where: { $0.isLetter || $0.isNumber }) {
                        self.halt(nack: .userInput, keepingDictation: true)
                    }
                }
                input.transcript = { [weak self, weak input] text in
                    guard let self, self.dictation === input, self.live?.provider == route.rawValue,
                          !self.localMuted, !self.closed, !self.stopped else { return }
                    self.stopSpeaking()
#if DEBUG
                    if let accepts = self.config.benchmarkSpeech, !accepts(text) { return }
#endif
                    if self.localWatchRequest(text) { return }
                    self.resumeInput()
                    self.previewLabel(text)
                    self.send(EventType.inputTextAppend, InputTextAppend(text: text, spoken: true))
                }
                input.problem = { [weak self, weak input] message in
                    guard let self, self.dictation === input else { return }
                    self.stopLive()
                    self.events.liveState(LiveState(on: false, provider: provider, fps: nil, error: message))
                }
                dictation = input
            } else if route == .device {
                localRoute = nil
                events.liveState(LiveState(on: false, provider: provider, fps: nil,
                                           error: "Choose a speech model in Settings → Voice."))
                return
            }
        }
        stopped = false
        tap?.resetKillSwitch()
        send(EventType.liveStart, LiveStart(provider: provider, speak: speakLive, responsive: responsive ? true : nil))
    }

    /// Call on main before the first chunk from a restarted input timeline.
    /// Flush both local recognition and the planner's partial audio, without
    /// reopening a muted mic or clearing the conversation.
    public func localInputDiscontinuity() {
        guard let route = localRoute, live?.provider == route.rawValue, !localMuted, !closed, !stopped else { return }
        if route == .planner {
            // The service owns the recognizer on this route.
            muteLocalLive(true)
            muteLocalLive(false)
        } else {
            // An input glitch alone should not turn off screen following.
            lastLocalPCM = nil
            suppressingMic = false
            replyDetector = LocalUtterance(fast: true)
            dictation?.reset()
            dictation?.prepare()
        }
    }

    /// Called only on the main queue. A local mic never falls through to
    /// sendAudio while the ownership or Live response is still pending.
    public func localLiveAudio(_ chunk: Data, seq: UInt32, capturedAt: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let route = localRoute, live?.provider == route.rawValue, !localMuted, !closed, !stopped else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let delayed = now - capturedAt >= 0.8
        if let last = lastLocalPCM, delayed || capturedAt - last >= 0.8 || capturedAt < last {
            // A suspended tap or congested UI must not splice a stale
            // command into the next utterance. Both routes discard PCM.
            localInputDiscontinuity()
        }
        guard !delayed else { return }
        lastLocalPCM = capturedAt
        if playbackActive { echoUntil = now + 0.30 }
        if let output = headphoneOutput, currentOutput() != output {
            headphoneOutput = nil
            // Flush the partial utterance on both speech paths. Otherwise
            // words from two different routes can become a single request.
            localInputDiscontinuity()
            events.outputChanged()
            return
        }
        if now < echoUntil {
            // Speaker playback is suppressed unless the user has identified
            // the current output as headphones for this session.
            guard headphoneOutput != nil else {
                // A phrase begun before playback must not be completed by
                // unrelated words after a gap of several seconds.
                if !suppressingMic {
                    suppressingMic = true
                    dictation?.reset()
                }
                return
            }
            if overlay?.model.confirm != nil { return }
            _ = replyDetector.append(chunk)
            if replyDetector.recording {
                stopSpeaking()
                echoUntil = 0
                replyDetector = LocalUtterance(fast: true)
            }
        }
        suppressingMic = false
        switch route {
        case .device: dictation?.feed(chunk)
        case .planner: sendAudio(chunk, seq: seq)
        }
    }

    public func muteLocalLive(_ muted: Bool) {
        guard localRoute != nil else { return }
        localMuted = muted
        suppressingMic = false
        lastLocalPCM = nil
        if muted {
            (speaker as? NeuralSpeech)?.clearRecentSpeech()
            endReplyDraft()
            dismissLocalPreview()
            dictation?.reset()
            replyDetector = LocalUtterance(fast: true)
        } else { dictation?.prepare() }
        var update = SessionConfigUpdate()
        update.live_muted = muted
        send(EventType.sessionConfig, update)
    }

    private func finishLocalLive() {
        guard localRoute != nil else { return }
        endReplyDraft()
        dismissLocalPreview()
        dictation?.reset()
        dictation = nil
        replyDetector = LocalUtterance(fast: true)
        headphoneOutput = nil
        localMuted = false
        suppressingMic = false
        localRoute = nil
        lastLocalPCM = nil
        echoUntil = 0
        releaseSpeaker()
    }

    public func stopLive() {
        finishLocalLive()
        send(EventType.liveStop, [String: String]())
        voice.flush()
    }

    func answerAX(_ q: AXQuery) {
#if DEBUG
        if config.benchmarkSpeech != nil { return }
#endif
        // A session with a target app answers about that target only (in
        // Private mode, the process the capture is bound to); the query's own
        // `app` is ignored.
        let target = config.targetApp ?? q.app
        let bound = config.isPrivate ? capturer?.bound : nil
        let allowSelf = config.allowSelfTarget
        let mapping = latest
        let t0 = Date()
        axWork.async { [weak self] in
            let app = AXSearch.app(target: target, bound: bound, allowSelfTarget: allowSelf)
            let (name, els) = AXSearch.elements(of: app, mapping: mapping)
            let wins = AXSearch.windowRects(of: app, mapping: mapping)
            DispatchQueue.main.async {
                guard let self else { return }
                self.send(EventType.axResult, AXResult(queryID: q.query_id, app: name, elements: els, windows: wins,
                                                          frame: mapping.map { [$0.shotW, $0.shotH] }))
                self.events.axQuery(q, els.count, Date().timeIntervalSince(t0) * 1000)
            }
        }
    }

    var blankTimer: Timer?

    /// Gray frames shaped like the main display (no pixels from the screen).
    /// With no active display (screen locked and asleep, or a headless
    /// machine) they take a fixed 1440 x 900 point shape instead.
    func startBlankFrames() {
        let display = Displays.all().first
            ?? DisplayGeometry(id: CGMainDisplayID(), x: 0, y: 0, widthPt: 1440, heightPt: 900, scale: 2)
        let map = Displays.mapping(for: display)
        guard let jpeg = Self.grayJPEG(width: map.shotW, height: map.shotH) else { return }
        var seq: UInt32 = 0
        let tick = { [weak self] in
            guard let self, !self.stopped else { return }
            seq &+= 1
            self.sendFrame(CapturedFrame(jpeg: jpeg, seq: seq, ts: self.clock.now(), width: map.shotW, height: map.shotH,
                                         display: display))
        }
        tick()
        blankTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in tick() }
    }

    static func grayJPEG(width: Int, height: Int) -> Data? {
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 0.85, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let img = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }

#if DEBUG
    public func benchmarkFrame(_ jpeg: Data, width: Int, height: Int) {
        guard config.benchmarkSpeech != nil, config.mode == .guide, !config.captureEnabled,
              !config.inputTap, config.ownerToken != nil, config.targetApp == nil, !closed else { return }
        let display = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: Double(width), heightPt: Double(height), scale: 1)
        sendFrame(CapturedFrame(jpeg: jpeg, seq: lastFrameSeq &+ 1, ts: clock.now(),
                                width: width, height: height, display: display))
    }
#endif

    func sendFrame(_ f: CapturedFrame) {
        guard connection.isOpen, mayTalk else { return }
        if following, let latest, latest != f.mapping { setScreenFollowing(false) }
        lastCaptureFailure = nil
        lastFrameSeq = max(lastFrameSeq, f.seq)
        // A frame goes out: whatever held frames before (even a capture that
        // was restarted while holding) is over.
        if framesHeld != nil { heldFrames(nil, since: 0) }
        connection.send(media: MediaFrame(kind: .jpeg, ts: f.ts, seq: f.seq, payload: f.jpeg))
        send(EventType.mediaFrameMeta, f.meta)
        dispatchFrames.record(f)
        frames[f.seq] = f.mapping
        if frames.count > 64, let oldest = frames.keys.min() { frames[oldest] = nil }
        latest = f.mapping
        events.frame(f)
        offerLabelFrame(f)
        refreshElements(seq: f.seq, mapping: f.mapping)
    }

    // MARK: element tables (ax.elements)

    var tables = ElementTableStore<AXNode>()
    var lastTable: (id: String, entries: [ElementEntry<AXNode>], size: [Int])?
    var readingElements = false
    var pendingElements: (seq: UInt32, mapping: Mapping)?
    public private(set) var elementReads: [Double] = []  // ms per table read, for logs and benches

    /// After each frame, read the target app's element table for it and send
    /// it when it changed (else a short `unchanged` note, so the brain knows
    /// the table it has still holds for this frame). Only with a target app:
    /// the table holds that app's elements and nothing else (in Private mode,
    /// of the process instance the capture is bound to). One read at a time;
    /// the newest frame waiting goes next.
    func refreshElements(seq: UInt32, mapping: Mapping) {
        guard config.targetApp != nil, !stopped else { return }
        let bound = capturer?.bound
        if config.isPrivate && bound == nil { return }
        if readingElements {
            pendingElements = (seq, mapping)
            return
        }
        readingElements = true
        let target = config.targetApp
        let allowSelf = config.allowSelfTarget
        axWork.async { [weak self] in
            let t0 = Date()
            let app = AXSearch.app(target: target, bound: bound, allowSelfTarget: allowSelf)
            let (entries, truncated) = ElementReader.table(of: app, mapping: mapping)
            let ms = Date().timeIntervalSince(t0) * 1000
            DispatchQueue.main.async {
                guard let self else { return }
                self.readingElements = false
                self.elementReads.append(ms)
                if self.elementReads.count > 200 { self.elementReads.removeFirst(100) }
                self.publishTable(seq: seq, mapping: mapping, entries: entries, truncated: truncated)
                if let next = self.pendingElements {
                    self.pendingElements = nil
                    self.refreshElements(seq: next.seq, mapping: next.mapping)
                }
            }
        }
    }

    func publishTable(seq: UInt32, mapping: Mapping, entries: [ElementEntry<AXNode>], truncated: Bool) {
        guard connection.isOpen else { return }
        let size = [mapping.shotW, mapping.shotH]
        if let last = lastTable, last.size == size, ElementOrdering.sameTable(last.entries, entries) {
            send(EventType.axElements, AXElements(table: last.id, frameSeq: seq, frame: size, elements: nil, unchanged: true))
            return
        }
        let id = tables.add(entries)
        lastTable = (id, entries, size)
        send(EventType.axElements, AXElements(table: id, frameSeq: seq, frame: size, elements: entries.map(\.info),
                                              truncated: truncated ? true : nil))
    }

    /// The label the overlay shows for the brain's `label`. "Listening" is
    /// the brain's resting label: it sends it between tasks whether or not
    /// anything is heard. It shows only while this client's microphone is
    /// capturing, and as idle otherwise (public #1242). A client that
    /// streams no microphone never shows it (public #1182).
    static func shownLabel(_ label: String, microphoneOpen: Bool) -> String {
        !microphoneOpen && label == AgentLabel.listening.rawValue ? AgentLabel.idle.rawValue : label
    }

    /// This client's microphone is capturing now: the app's answer
    /// (`microphoneOpen`) when it gives one, else whether Live or session-managed
    /// hands-free / push-to-talk audio is active.
    var microphoneCapturing: Bool {
        config.sendsMicrophone && (microphoneOpen?() ?? (live != nil || continuousMicActive || pttActive || liveMicActive))
    }

    /// The frontmost app name the brain may see (it goes into the planner's
    /// context): in Private mode only the target's own name, never another
    /// app's; on the whole screen, whichever app is in front.
    static func reportedFrontmost(name: String?, pid: pid_t?, hasTarget: Bool, targetPID: pid_t?) -> String? {
        guard hasTarget else { return name }
        guard let pid, let targetPID, pid == targetPID else { return nil }
        return name
    }

    /// The front app's bundle id for client.state, only while a key line
    /// would go to that same app (`keysPID`: `Executor.targetPID(at: nil)`).
    /// In Background mode keys go to the app last acted on, which need not be
    /// in front: a Return for a chat window behind must not borrow the
    /// exemption of the editor in front. Unknown or over 255 characters: nil.
    static func reportedBundle(_ bundle: String?, frontPID: pid_t?, keysPID: pid_t?) -> String? {
        guard let bundle, bundle.count <= 255, let frontPID, let keysPID, frontPID == keysPID else { return nil }
        return bundle
    }

    /// Frames held for a while (SecureFieldMask): the brain pauses until they
    /// flow again, and the user sees why.
    var framesHeld: (why: SecureFieldMask.Hold, since: Double)?
    /// The last frame seq sent this session, across capture restarts.
    var lastFrameSeq: UInt32 = 0

    /// When ScreenCaptureKit last delivered a real frame (never the gray
    /// self-test frames). Proof that Screen Recording works even when
    /// `CGPreflightScreenCaptureAccess()` says it does not.
    public private(set) var lastScreenFrameAt: Date?

    /// Called on the main queue for every captured screen frame.
    public func noteScreenFrame(at date: Date = Date()) {
        lastScreenFrameAt = date
    }

    func heldFrames(_ why: SecureFieldMask.Hold?, since: Double) {
        if why != nil {
            dispatchFrames.suspend()
            (speaker as? NeuralSpeech)?.clearRecentSpeech()
            endReplyDraft()
            dismissLocalPreview()
        }
        framesHeld = why.map { ($0, since) }
        if let why {
            events.log("frames held for \(Int(clock.now() - since)) s: \(why.rawValue)")
            overlay?.model.showError(why.overlayText)
        } else {
            events.log("frames flow again")
        }
        lastState = nil  // report the change now
        publishState(force: true)
    }

    func publishState(force: Bool = false) {
#if DEBUG
        if config.benchmarkSpeech != nil { return }
#endif
        guard mayTalk else { return }
        let front = Apps.frontmost
        let p = Displays.pointer
        guard !busy || force else { return }
        let targetPID = config.targetApp.flatMap { t in capturer?.bound?.pid ?? ScreenCapturer.targetProcess(t)?.processIdentifier }
        let frontName = Self.reportedFrontmost(name: front?.localizedName, pid: front?.processIdentifier,
                                               hasTarget: config.isPrivate, targetPID: targetPID)
        // What Space or Return would press, for the brain's safety gate: read
        // only from the app AX may read (the target, else the frontmost app),
        // off the main thread so an app that hangs cannot stall the client;
        // the next report carries it.
        // Each read carries the last command that had run when it started
        // (`after_cmd`): the brain discards a read that a later focus-moving
        // command may have made stale, however late the read arrives.
        if AXPermission.trusted, !readingFocus {
            readingFocus = true
            let app = AXSearch.app(target: config.targetApp, bound: capturer?.bound, allowSelfTarget: config.allowSelfTarget)
            let after = lastRanCmd
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let f = AXSearch.focus(of: app)
                DispatchQueue.main.async {
                    self?.lastFocus = f
                    self?.lastFocusAfter = after
                    self?.readingFocus = false
                }
            }
        }
        let focus = lastFocus
        var s = ClientState(held: executor.held.names, frontmostApp: frontName, pointerX: p.x.rounded(), pointerY: p.y.rounded(),
                            axFocus: focus.map { ($0.role, $0.title) }, focusContext: focus?.context,
                            focusAfterCmd: lastFocusAfter)
        // Its bundle id under the same rule, and only while keys go to it:
        // the safety gate lets Return in a text area run only in a short list
        // of editor apps it names.
        s.frontmost_bundle = Self.reportedBundle(
            Self.reportedFrontmost(name: front?.bundleIdentifier, pid: front?.processIdentifier,
                                   hasTarget: config.isPrivate, targetPID: targetPID),
            frontPID: front?.processIdentifier, keysPID: executor.targetPID(at: nil))
        s.frames_held = framesHeld?.why.rawValue
        s.frames_held_since = framesHeld?.since
        // Only on change, and the pointer only coarsely, to keep traffic low.
        var coarse = s
        coarse.pointer = .init(x: (p.x / 50).rounded() * 50, y: (p.y / 50).rounded() * 50)
        guard coarse != lastState else { return }
        lastState = coarse
        var data = (try? JSONValue.from(s)) ?? [:]
        if case .object(var o) = data {
            o["drive_consent"] = .bool(config.driveConsent)
            data = .object(o)
        }
        connection.send(Envelope(type: EventType.clientState, session: sessionID, ts: clock.now(), data: data))
    }

    // MARK: - Incoming

    func handle(_ env: Envelope) {
        // Before the brain is verified only session.created counts: no
        // command, AX query or confirmation from it runs.
        guard mayTalk || env.type == EventType.sessionCreated else { return }
        switch env.type {
        case EventType.sessionCreated:
            guard !brainVerified else { return }  // one per session
            if let c = try? env.payload(SessionCreated.self), created(c) {
                sessionID = c.session
                seenCmds.reset()  // a new session numbers its commands from 1 again
                events.connected(c)
            }
        case EventType.labelUpdated:
            if let l = try? env.payload(LabelUpdated.self) {
                // The first response can take seconds. A confirmation
                // is waiting for the user to click or type.
                planning = l.label == "Thinking" || l.label == "Working"
                if l.label == "Paused" || l.label == "Listening" {
                    takeoverPending = false
                    let returning = l.label == "Listening" && followWindow != nil
                    halt(nack: nil, keepingDictation: returning)
                    if returning { afterQuestion() }
                }
                overlay?.model.setLabel(Self.shownLabel(l.label, microphoneOpen: microphoneCapturing), detail: l.detail)
                events.label(l)
            }
        case EventType.commands:
            guard !takeoverPending else { return }  // old commands may still be in flight
            if let c = try? env.payload(CommandsEvent.self) {
                // A command delivered again never runs twice; the brain
                // already has (or will get) the first run's result.
                let fresh = c.cmds.filter { cmd in
                    if seenCmds.take(cmd.cmd_id) { return true }
                    events.log("cmd \(cmd.cmd_id): delivered again, not run")
                    return false
                }
                queue += fresh.map { var w = $0; if w.frame_seq == nil { w.frame_seq = c.frame_seq }; return w }
                pump()
            }
        case EventType.safetyStarted, EventType.safetyFinished:
            if let s = try? env.payload(SafetyEvent.self) {
                if env.type == EventType.safetyStarted { preview(s) }
                events.safety(s, env.type == EventType.safetyFinished)
                // Blocked, or allowed and then not sent after all (stale target,
                // repeat guard): no click comes, so the cursor goes back now.
                if s.outcome == "block" || s.withdrawn == true { overlay?.model.cancelPreview() }
                if s.outcome == "block" { overlay?.model.showError(s.reason ?? "Blocked for safety") }  // showError fits it in 40
            }
        case EventType.confirmRequest:
            guard !takeoverPending else { return }
            if let r = try? env.payload(ConfirmRequest.self) { confirm(r) }
        case EventType.inkDraw:
            if let i = try? env.payload(InkDraw.self) { ink(i) }
        case EventType.say:
            if let s = try? env.payload(SayEvent.self) {
                say(s.text)
                // Direct history answers have no task.updated.
                // Only resume an existing, unexpired through-questions grant.
                if s.local_answer == true, localRoute != nil {
                    if followPaused, followQuestion == nil, !planning {
                        resumeAfterAnswer = true
                        afterQuestion()
                    }
#if DEBUG
                    events.localAnswerCompleted()
#endif
                }
            }
        case EventType.taskUpdated:
            if let t = try? env.payload(TaskUpdated.self) {
                if localRoute != nil {
                    if t.state == "active" {
                        if followPaused {
                            followQuestion = t.task_id
                            resumeAfterAnswer = false
                        } else { setScreenFollowing(false) }
                        if labelPreview.watching { labelPreview.cancel() }
                    } else if t.task_id == followQuestion {
                        followQuestion = nil
                        if t.state == "done" {
                            resumeAfterAnswer = true
                            afterQuestion()
                        } else { setScreenFollowing(false) }
                    }
                    if t.state == "active", !stopped, !takeoverPending, !closed {
                        if draftTaskID != t.task_id { endReplyDraft() }
                        draftTaskID = t.task_id
                    } else if draftTaskID == t.task_id { endReplyDraft() }
                }
                if t.state == "done", overlay?.model.state != .error { overlay?.model.set(state: .done) }
                events.task(t)
            }
        case EventType.axQuery:
            if let q = try? env.payload(AXQuery.self) { answerAX(q) }
        case EventType.liveState:
            if let l = try? env.payload(LiveState.self) {
                if l.on, l.tokens != nil {
                    if live != nil { events.liveState(l) }
                    return
                }
                if l.on, let route = localRoute, l.provider != route.rawValue {
                    stopLive()
                    events.liveState(LiveState(on: false, provider: nil, fps: nil,
                                               error: "Local Live could not verify the selected model."))
                    return
                }
                if !l.on { finishLocalLive() }
                live = l.on ? l : nil
                if l.on && !localMuted { dictation?.prepare() }
                if !l.on { voice.flush() }
                if listenMode == .live { syncContinuousMicrophone() }
                overlay?.model.set(state: l.on && config.sendsMicrophone ? .listening : .idle)
                if let e = l.error { overlay?.model.showError(e) }
                events.liveState(l)
            }
        case EventType.hostChatDelegate:
            if let d = try? env.payload(HostChatDelegate.self) {
                events.chatDelegate(d)
            }
        case EventType.voiceWake:
            if let w = try? env.payload(VoiceWake.self) {
                resumeInput()
                if !w.text.isEmpty { overlay?.model.transcript(w.text) }
                events.voiceWake(w)
            }
        case EventType.voiceTranscript:
            if let t = try? env.payload(VoiceTranscript.self) {
                if t.woke == true { resumeInput() }
                if !t.text.isEmpty { overlay?.model.transcript(t.text) }
                events.voiceTranscript(t)
            }
        case EventType.liveTranscript:
            if let t = try? env.payload(LiveTranscript.self) {
                if t.reading == true {
                    guard t.role == "agent", t.final == false, let route = localRoute, live?.provider == route.rawValue,
                          framesHeld == nil, !closed, !stopped, !takeoverPending,
                          t.text.count <= 48, t.text.allSatisfy({ $0.isNumber || "-. →".contains($0) }) else { return }
                    if let id = t.follow_id {
                        guard id == followID, !localMuted, config.mode == .guide else { return }
                    } else {
                        guard let task = draftTaskID, !localMuted else { return }
                        if config.mode == .guide, speakLive {
                            (speaker as? NeuralSpeech)?.prepareReading(t.text, task: task)
                        }
                    }
                    showReading(t.text)
                    return
                }
                if let token = t.follow_id {
                    guard followID == token, let route = localRoute, live?.provider == route.rawValue,
                          t.role == "agent", t.final == true, config.mode == .guide, framesHeld == nil,
                          !closed, !stopped, !localMuted, !takeoverPending else { return }
                    showReading("")
                    if t.text.isEmpty { setScreenFollowing(false); return }
                    // Never queue a backlog of narration or interpret captions as commands.
                    if !playbackActive && (speaker as? NeuralSpeech)?.isPreparing != true {
                        say(String(t.text.prefix(320)))
                    }
                    else { events.say(String(t.text.prefix(320))) }
                    return
                }
                if t.role == "user", t.final == true { pauseForQuestion() }
                if t.role == "agent", t.final == false, localRoute != nil || live == nil {
                    guard draftTaskID != nil, let route = localRoute, live?.provider == route.rawValue,
                          framesHeld == nil, !closed, !stopped, !takeoverPending else { return }
                    showReading("")
                    events.localReplyDraft(String(t.text.prefix(240)))
                    return
                }
                if localRoute == .planner, !localMuted, t.role == "user", t.final == true { previewLabel(t.text) }
                if t.role == "user" { overlay?.model.transcript(t.text) } else { overlay?.model.say(t.text) }
                events.liveTranscript(t)
            }
        case EventType.liveActivity:
            if let a = try? env.payload(LiveActivity.self) {
                if a.interrupted == true { voice.flush() }
                if a.who == "user", a.active, !busy { overlay?.model.set(state: .listening) }
                events.liveActivity(a)
            }
        case EventType.clockReport:
            if let c = try? env.payload(ClockReport.self) { events.clock(c) }
        case EventType.error:
            if let e = try? env.payload(ErrorEvent.self) {
                if e.code == "audio", e.speech_fallback == true, config.onDeviceSpeech != nil {
                    let pcm = talk.take()
                    if !pcm.isEmpty {
                        Task { await self.transcribeOnDevice(pcm, after: e) }
                        return
                    }
                }
                if e.code == "insert" || e.code == "bad_event" { insertPending = false }  // that Insert will not come down
                // A plain line that fits; the app puts the whole reason in the answer card.
                overlay?.model.showError(CompanionNotice.error(code: e.code, message: e.message).short)
                events.error(e)
            }
        default:
            events.log("unhandled event \(env.type)")
        }
    }

    /// The gate is deciding a line that acts at a point: fly the cursor there
    /// now, so the user sees where it will act before the decision lands.
    /// Feedback only: nothing is posted until the line itself arrives, and
    /// the preview lands with no click ripple. A block, a declined or timed
    /// out confirmation, a withdrawn line or Stop takes it back
    /// (`BuddyModel.cancelPreview`).
    func preview(_ s: SafetyEvent) {
        guard !takeoverPending, !stopped, config.flyToTargets, let o = overlay,
              let p = Self.previewPoint(s, mapping: s.frame_seq.flatMap { frames[$0] } ?? latest) else { return }
        o.model.preview(to: p)
    }

    /// The global point a `computer.safety.started` target names, or nil.
    static func previewPoint(_ s: SafetyEvent, mapping: Mapping?) -> CGPoint? {
        guard let t = s.target, let m = mapping, t.x.isFinite, t.y.isFinite else { return nil }
        let g = m.toGlobal(t.x, t.y)
        return CGPoint(x: g.x, y: g.y)
    }

    /// The pill waits the shorter of the brain's countdown and Settings.
    /// A missing or nonsense value falls back to the 10 s cap.
    static func confirmWait(requested: Double, limit: Double) -> Double {
        let cap = limit.isFinite && limit > 0 ? limit : 10
        let asked = requested.isFinite && requested > 0 ? requested : cap
        return min(asked, cap)
    }

    func confirm(_ r: ConfirmRequest) {
        dismissLocalPreview()
        if let o = overlay {
            o.model.requestConfirm(id: r.confirm_id, summary: r.summary,
                                   countdown: Self.confirmWait(requested: r.countdown_s, limit: confirmCountdown))
        }
        if let handler = events.confirmRequest {
            handler(r)
        } else if overlay == nil {
            let ok = config.autoConfirm ?? false
            events.log("confirmation \(ok ? "approved" : "denied") by --confirm policy")
            send(EventType.confirmReply, ConfirmReply(confirmID: r.confirm_id, approved: ok))
        }
    }

    func ink(_ i: InkDraw) {
        guard let o = overlay, let m = latest else { return }
        let x = i.params["x"]?.double ?? 0, y = i.params["y"]?.double ?? 0
        let w = i.params["w"]?.double ?? i.params["r"].map { ($0.double ?? 10) * 2 } ?? 40
        let h = i.params["h"]?.double ?? w
        let a = m.toGlobal(x, y), b = m.toGlobal(x + w, y + h)
        let color = Theme.Palette.canopy
        o.model.draw(.init(shape: i.shape, rect: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y), color: color,
                           until: BuddyModel.now + Double(i.ttl_ms ?? 1200) / 1000, text: i.params["text"]?.string,
                           clip: inkClip(m)))
    }

    /// A `say` line: the bubble, and the voice unless Live is talking itself.
    func say(_ text: String) {
        let replyID = draftTaskID
        endReplyDraft(delivering: true)
        defer { (speaker as? NeuralSpeech)?.discardReading() }
        overlay?.model.say(text)
        if live == nil, !stopped {
            speaker?.speak(text)
        } else if localRoute != nil, speakLive, !stopped, let system = speaker as? LocalReplySpeaker {
            // Suppress the speaker tail and the brief synth startup delay.
            replyDetector = LocalUtterance(fast: true)
            echoUntil = ProcessInfo.processInfo.systemUptime + 0.35
            if let neural = system as? NeuralSpeech {
                neural.speak(text, task: replyID, localLive: true) { [weak self] in
                    if let replyID { self?.events.localPlaybackStarted(replyID) }
                }
            } else {
                system.speak(text)
            }
        }
        events.say(text)
    }

    /// Where ink may land: the target app's windows (the process the capture
    /// is bound to), else the frame's area. Global points.
    func inkClip(_ m: Mapping?) -> [CGRect]? {
        if config.targetApp != nil {
            guard let pid = capturer?.bound?.pid else { return m.map { [Self.area($0)] } ?? [] }
            return ScreenCapturer.windowBounds(pid: pid).map { CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h) }
        }
        return m.map { [Self.area($0)] }
    }

    static func area(_ m: Mapping) -> CGRect {
        CGRect(x: m.display.x, y: m.display.y, width: m.display.widthPt, height: m.display.heightPt)
    }

    /// Point and draw lines: what they show, in global points (pure, testable).
    /// `area`: the element's frame for `#N` lines; `bounds`: its display.
    static func mark(for c: Command, mapping m: Mapping?, area: CGRect? = nil, at center: CGPoint? = nil,
                     bounds: CGRect? = nil) -> GuideMark? {
        func g(_ x: Int, _ y: Int) -> CGPoint? { m.map { let p = $0.toGlobal(Double(x), Double(y)); return CGPoint(x: p.x, y: p.y) } }
        switch c {
        case .pointAt(let x, let y, let label):
            guard let p = g(x, y) else { return nil }
            return GuideMark(kind: "point", point: p, rect: CGRect(origin: p, size: .zero), label: label)
        case .pointElement(_, let label):
            guard let p = center else { return nil }
            return GuideMark(kind: "point", point: p, rect: area ?? CGRect(origin: p, size: .zero), label: label)
        case .draw(let d):
            guard let place = DrawGeometry.place(d, mapping: m, element: d.element != nil ? area : nil, bounds: bounds) else {
                return d.shape == .answer || d.shape == .erase ? GuideMark(kind: d.shape.rawValue, label: d.text ?? d.id) : nil
            }
            let point = d.shape == .arrow || d.shape == .line ? place.points.last : place.anchor
            return GuideMark(kind: d.shape.rawValue, point: point, rect: place.rect, label: d.text)
        case .clearInk:
            return GuideMark(kind: "clear")
        default:
            return nil
        }
    }

    /// Show a point or `clear`. The overlay flies, the real pointer never moves.
    /// Draw lines go through `runDraw`, which can refuse them.
    func show(_ c: Command, mapping: Mapping?, outcome out: ExecOutcome) {
        guard let mark = Self.mark(for: c, mapping: mapping, area: out.area, at: out.cursor) else { return }
        dismissLocalPreview()
        events.guide(mark)
        guard let o = overlay else { return }
        let store = o.drawing.store
        let now = BuddyModel.now
        switch mark.kind {
        case "clear":
            o.model.clearInk()
            store.clear(byUser: false)
        case "point":
            guard let p = mark.point else { return }
            o.model.point(to: p)
            var below = p.y + 34  // under the companion, which lands on the point
            if let r = mark.rect, r.width > 2, r.height > 2 {  // an element: outline it too
                try? store.add(DrawItem(spec: DrawSpec(shape: .box), place: DrawPlacement(rect: r.insetBy(dx: -4, dy: -4)), start: now))
                below = max(below, r.maxY + 8)
            }
            if let label = mark.label, !label.isEmpty {
                try? store.add(DrawItem(spec: DrawSpec(shape: .label, text: label),
                                        place: DrawPlacement(rect: CGRect(origin: p, size: .zero), anchor: CGPoint(x: p.x, y: below)),
                                        start: now))
            }
        default:
            break
        }
    }

    /// A draw line: place it, check it (drawing paused, password fields,
    /// limits), show it, then acknowledge. A refusal is an ordinary error
    /// (draw_secure_field, draw_limit, draw_paused); the brain only tells the
    /// model, the run goes on.
    func runDraw(_ cmd: WireCommand, _ spec: DrawSpec, mapping: Mapping?, element: (node: AXNode, frame: CGRect)?, ticket: UUID) {
        dismissLocalPreview()
        func done(_ out: ExecOutcome) { if generation == ticket { finish(cmd, out) } }
        guard let o = overlay else {
            done(ExecOutcome(ok: true, via: "overlay", postedAt: clock.now()))
            return
        }
        let store = o.drawing.store
        if spec.shape == .erase {
            if let name = spec.id {
                store.erase(name: name)
            } else if let place = DrawGeometry.place(spec, mapping: mapping) {
                store.erase(touching: place.rect)
            }
            events.guide(GuideMark(kind: "erase", label: spec.id))
            done(ExecOutcome(ok: true, via: "overlay", postedAt: clock.now()))
            return
        }
        let pointer = Displays.pointer
        let displays = Displays.all()
        var guess = pointer
        if let e = element {
            guess = CGPoint(x: e.frame.midX, y: e.frame.midY)
        } else if let m = mapping, spec.nums.count >= 2 {
            let g = m.toGlobal(Double(spec.nums[0]), Double(spec.nums[1]))
            guess = CGPoint(x: g.x, y: g.y)
        }
        let bounds = OverlayGeometry.display(for: guess, in: displays).map(OverlayGeometry.frame(of:))
        let placed = DrawGeometry.place(spec, mapping: mapping, element: element?.frame, bounds: bounds)
            ?? (spec.shape == .answer ? DrawPlacement(rect: CGRect(origin: pointer, size: .zero), anchor: pointer) : nil)
        guard let place = placed else {
            done(ExecOutcome(ok: false, error: "no_frame_mapping", via: "none"))
            return
        }
        if store.paused {
            done(ExecOutcome(ok: false, error: "draw_paused: the user turned drawing off", via: "none"))
            return
        }
        let target = config.targetApp
        let free = spec.shape == .answer && spec.nums.isEmpty && element == nil
        let center = CGPoint(x: place.rect.midX, y: place.rect.midY)
        axWork.async { [weak self] in
            // The window it sits on (it follows that window), and that app's
            // password fields: frames only, never values, never sent.
            guard let self else { return }
            let pid = target.flatMap { Apps.find($0)?.processIdentifier } ?? element?.node.pid
            let found = free ? (window: nil, fields: []) : self.drawLookup(center, pid, element == nil)
            let win = found.window
            let covers = SecureFields.covers(place, shape: spec.shape, fields: found.fields)
            DispatchQueue.main.async {
                guard self.generation == ticket else { return }
                if covers {
                    done(ExecOutcome(ok: false, error: "draw_secure_field: never drawn over a password field", via: "none"))
                    return
                }
                var start = BuddyModel.now
                var drawTime = 0.45
                if spec.shape.isInk || spec.shape == .stroke {
                    let speed = Double(spec.speed ?? (spec.shape == .marker ? 900 : spec.shape == .stroke ? 1400 : 700))
                    drawTime = Polyline.duration(place.points, speed: speed)
                    if spec.shape.isInk { start += o.model.trace(place.points, duration: drawTime) }
                }
                let item = DrawItem(spec: spec, place: place, start: start, drawTime: drawTime, window: win?.id,
                                    onElement: element != nil)
                do {
                    try store.add(item, element: element?.node)
                } catch DrawError.limit(let why) {
                    done(ExecOutcome(ok: false, error: why, via: "none"))
                    return
                } catch {
                    done(ExecOutcome(ok: false, error: "draw_limit", via: "none"))
                    return
                }
                if let w = win { o.drawing.anchor(window: w.id, origin: w.origin) }
                self.events.guide(GuideMark(kind: spec.shape.rawValue,
                                            point: spec.shape == .arrow || spec.shape == .line ? place.points.last : place.anchor,
                                            rect: place.rect, label: spec.text))
                done(ExecOutcome(ok: true, via: "overlay", postedAt: self.clock.now(), cursor: place.anchor))
            }
        }
    }

    // MARK: - Commands

    /// Run queued commands one at a time; acknowledge each.
    func pump() {
        guard inFlight == nil, !queue.isEmpty, !pacing else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let lastAction, now - lastAction < actionInterval {
            pacing = true
            let ticket = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + actionInterval - (now - lastAction)) { [weak self] in
                guard let self, self.generation == ticket else { return }
                self.pacing = false
                self.pump()
            }
            return
        }
        lastAction = now
        let cmd = queue.removeFirst()
        inFlight = cmd
        busy = true
        // An Insert's `type` line, checked before any backend is picked.
        if insertPending, case .type? = CommandParser.parse(cmd.line)?.command {
            insertPending = false
            let mode = cmd.mode.flatMap(InputMode.init(rawValue:)) ?? config.mode
            if let refusal = Self.insertRefusal(mode: mode, targetApp: config.targetApp, targetFrontmost: targetFrontmost()) {
                finish(cmd, ExecOutcome(ok: false, error: refusal, via: "none"))
                return
            }
        }
        guard let backend = backend(for: cmd) else {
            finish(cmd, ExecOutcome(ok: false, error: "mode_unavailable", via: "none"))
            return
        }
        let ticket = generation
        let mapping = cmd.frame_seq.flatMap { frames[$0] } ?? latest
        let parsed = CommandParser.parse(cmd.line, width: mapping?.shotW, height: mapping?.shotH)
        guard let p = parsed, let command = p.command else {
            var reason = "unparsed"
            if case .rejected(let r)? = parsed?.result { reason = r }
            finish(cmd, ExecOutcome(ok: false, error: "bad_command: \(reason)", via: "none"))
            return
        }
        if dispatchFrames.rejects(command, seq: cmd.frame_seq, now: clock.now()) {
            finish(cmd, ExecOutcome(ok: false, error: "stale_target", via: "none"))
            return
        }
        if command.element != nil {
            runElement(cmd, command, backend: backend, ticket: ticket)
            return
        }
        if case .copyRegion = command {
            // No screen point to act on, so no stale check: the picture is the
            // frame region the model chose, cut by the brain.
            finish(cmd, backend.copyPicture(cmd.image.flatMap { Data(base64Encoded: $0.png) }))
            return
        }
        // Never block the serial input queue (and therefore Stop) on a wait.
        if case .wait(let ms) = command {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms)) { [weak self] in
                guard let self, self.generation == ticket else { return }
                self.finish(cmd, ExecOutcome(ok: true, via: "noop", postedAt: self.clock.now()))
            }
            return
        }
        if command.isShow {
            // Point and ink: the executor checks the mode (and posts nothing),
            // then the overlay shows it; the ack does not wait for the flight.
            let out = backend.execute(command, mapping: mapping)
            if out.ok, case .draw(let d) = command {
                runDraw(cmd, d, mapping: mapping, element: nil, ticket: ticket)
                return
            }
            if out.ok { show(command, mapping: mapping, outcome: out) }
            finish(cmd, out)
            return
        }
        // The action runs now; the cursor flies to the target alongside it.
        if let pt = command.point, let m = mapping, let o = overlay, config.flyToTargets {
            let g = m.toGlobal(Double(pt.x), Double(pt.y))
            o.model.fly(to: CGPoint(x: g.x, y: g.y))
        }
        work.async { [weak self] in
            // Stopped while this waited on the queue: post nothing.
            guard let self, self.generation == ticket else { return }
            if self.dispatchFrames.rejects(command, seq: cmd.frame_seq, now: self.clock.now()) {
                DispatchQueue.main.async {
                    guard self.generation == ticket else { return }
                    self.finish(cmd, ExecOutcome(ok: false, error: "stale_target", via: "none"))
                }
                return
            }
            let out = backend.execute(command, mapping: mapping)
            DispatchQueue.main.async {
                guard self.generation == ticket else { return }
                self.finish(cmd, out)
            }
        }
    }

    /// What the brain gets for one command: `error` and `observed` only,
    /// never `localNote`.
    /// `press #N` and friends: resolve N in the table the brain named, then
    /// re-read and act on the executor's queue (never on the main thread).
    func runElement(_ cmd: WireCommand, _ command: Command, backend: Executor, ticket: UUID) {
        guard let ref = cmd.element, ref.n == command.element, let entry = tables.lookup(table: ref.table, n: ref.n) else {
            // An unknown or dropped table: the brain replans on a newer one.
            finish(cmd, ExecOutcome(ok: false, error: "stale_target", via: "none"))
            return
        }
        let mapping = latest
        if let o = overlay, let c = entry.snapshot.center, config.flyToTargets, !command.isShow {
            o.model.fly(to: CGPoint(x: c.x, y: c.y))
        }
        work.async { [weak self] in
            // Stopped while this waited on the queue: post nothing.
            guard let self, self.generation == ticket else { return }
            if self.dispatchFrames.rejects(command, seq: cmd.frame_seq, now: self.clock.now()) {
                DispatchQueue.main.async {
                    guard self.generation == ticket else { return }
                    self.finish(cmd, ExecOutcome(ok: false, error: "stale_target", via: "none"))
                }
                return
            }
            let out = backend.executeElement(command, node: entry.ref, expected: entry.snapshot, mapping: mapping,
                                             axOnly: cmd.ax_only == true)
            DispatchQueue.main.async {
                guard self.generation == ticket else { return }
                if out.ok, case .draw(let d) = command, let area = out.area {
                    self.runDraw(cmd, d, mapping: mapping, element: (entry.ref, area), ticket: ticket)
                    return
                }
                if out.ok, command.isShow { self.show(command, mapping: mapping, outcome: out) }
                self.finish(cmd, out)
            }
        }
    }

    func commandResult(_ cmd: WireCommand, _ out: ExecOutcome) -> CommandResult {
        var obs = out.observedJSON
        if case .object(var o) = obs, !out.planned.isEmpty, config.mode == .dryRun {
            o["planned"] = .array(out.planned.prefix(12).map { .string($0.describe) })
            obs = .object(o)
        }
        return CommandResult(cmdID: cmd.cmd_id, ok: out.ok, at: out.postedAt ?? clock.now(), error: out.error, observed: obs)
    }

    func finish(_ cmd: WireCommand, _ out: ExecOutcome) {
        guard inFlight?.cmd_id == cmd.cmd_id else { return }  // NACKed meanwhile
        inFlight = nil
        busy = !queue.isEmpty
        lastRanCmd = cmd.cmd_id
        send(EventType.commandResults, CommandResults(results: [commandResult(cmd, out)]))
        // The local note may name another app: log and show it, never send it.
        // While the model may see Voice Station the pill can land in a frame, so
        // it then shows the error without the name.
        if let note = out.localNote {
            events.log("cmd \(cmd.cmd_id): \(note)")
            if let o = overlay { o.model.showError(o.visibleToCapture ? "Blocked by another app" : note) }
        }
        events.commandDone(cmd, out)
        if !queue.isEmpty {
            DispatchQueue.main.async { [weak self] in self?.pump() }
        }
    }

    // MARK: - Stop paths

    func userInput(_ d: InputArbiter.Decision) {
        switch d {
        case .ignore: return
        case .interrupt:
            halt(nack: .userInput)
            if takeoverPending { onTakeover?() }
        case .killAll:
            halt(nack: .escape)
            stopped = true
            onEmergencyStop?()
            overlay?.model.set(state: .paused, text: "Stopped")
        }
    }

    public func userStop() {
        stopped = true
        halt(nack: .escape)
        onEmergencyStop?()
    }

    /// Cancel pending work, release held input, tell the brain.
    func halt(nack scope: NackScope?, keepingDictation: Bool = false) {
        endReplyDraft()
        if !keepingDictation { dismissLocalPreview() }
        let interruptPlan = scope == .userInput && config.interruptsOnInput && planning && !takeoverPending
        planning = false
        overlay?.model.cancelPreview()  // nothing previewed runs after a stop
        let ids = ([inFlight] + queue.map { Optional($0) }).compactMap { $0?.cmd_id }
        queue.removeAll()
        pacing = false
        lastAction = nil
        insertPending = false
        if scope == .escape { finishLocalLive() }
        if scope == .userInput, interruptPlan || !ids.isEmpty {
            if !keepingDictation { dictation?.reset() }
            stopSpeaking()
        }
        if scope == .escape {
            voice.flush()
            escapePressed()
        }
        inFlight = nil
        busy = false
        generation = UUID()
        let released = work.sync {
            simulation.releaseAll()
            return executor.releaseAll()
        }
        guard let scope else { return }
        if interruptPlan || !ids.isEmpty || scope == .escape || !released.isEmpty {
            if scope == .userInput { takeoverPending = true }
            send(EventType.inputNack, InputNack(scope: scope, cmdIDs: ids, released: released))
            events.log("nack \(scope.rawValue) cmds=\(ids) released=\(released)")
        }
    }

    /// Release held keys and buttons if the process dies with them down.
    func installCrashRelease() {
        ClientSession.current = self
        atexit { ClientSession.current?.executor.releaseAll() }
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig) { s in
                ClientSession.current?.executor.releaseAll()
                signal(s, SIG_DFL)
                raise(s)
            }
        }
    }

    nonisolated(unsafe) static weak var current: ClientSession?
}
