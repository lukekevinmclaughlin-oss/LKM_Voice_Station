import VoiceStationClient
import VoiceStationCore
import SwiftUI

/// Settings: 760 x 540, styled after AI Station Alpha's Settings shell:
/// pale/obsidian sidebar rail with neutral monochrome icons (active icon turns accent),
/// pill search filter, sticky header bar, and flat hairline-divided group cards.
struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General"
        case voice = "Voice"
        case cloud = "Cloud & accounts"
        case localModels = "Models & folders"
        case safety = "Safety"
        case privacy = "Privacy"
        case shortcuts = "Shortcuts"
        case about = "About"
        var id: String { rawValue }

        var title: String { rawValue }

        var subtitle: String {
            switch self {
            case .general: return "Appearance, input mode, companion overlay, drawings and startup."
            case .voice: return "Microphone, on-device speech models and spoken replies."
            case .cloud: return "API connections, local server endpoints, Keychain keys and ChatGPT plan."
            case .localModels: return "Pick local LLM folders, scan GGUF & MLX models in place, and run locally."
            case .safety: return "Confirmations, countdown, Drive mode consent and emergency stop."
            case .privacy: return "Screen scope, Private mode, memory, per-app notes and macOS permissions."
            case .shortcuts: return "Global push-to-talk, command box and emergency stop keys."
            case .about: return "Version details, open-source notices and diagnostic report."
            }
        }

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .voice: return "mic"
            case .cloud: return "cloud"
            case .localModels: return "cpu"
            case .safety: return "shield"
            case .privacy: return "lock"
            case .shortcuts: return "command"
            case .about: return "info.circle"
            }
        }

        var keywords: String {
            switch self {
            case .general: return "general custom instructions focus responsiveness appearance theme dark manta light accent mode speed buddy overlay drawing cursor startup login updates onboarding"
            case .voice: return "local live voice mic microphone speech stt whisper parakeet language speak replies tts rate"
            case .cloud: return "cloud accounts models brain url provider api key keychain openai anthropic gemini openrouter siliconflow deepseek groq mistral xai together kie ollama lmstudio vllm custom headers chatgpt codex models.dev image video tts speech voice embedding rerank"
            case .localModels: return "models folders local llm gguf mlx llama.cpp llama-server folder load scan hugging face download token context ttl polite oom memory fit ai station alpha lm studio"
            case .safety: return "safety confirm risky countdown drive mode stop esc pointer tolerance"
            case .privacy: return "privacy screen private app share capture memory notes permissions accessibility recording microphone"
            case .shortcuts: return "shortcuts keys hotkey push to talk open command box stop esc"
            case .about: return "about version report diagnostic"
            }
        }
    }

    static let navGroups: [(title: String?, panes: [Pane])] = [
        ("Core", [.general, .voice, .cloud, .localModels]),
        ("Control & Trust", [.safety, .privacy, .shortcuts]),
        (nil, [.about]),
    ]

    @ObservedObject var state: AppState
    @ViewState var pane: Pane? = .general
    @ViewState var searchQuery = ""
    @StateObject var mic = MicrophonePermission()
    @StateObject var appNotes = AppNotesModel()
    @ViewState var reportNote: String?
    @ViewState var noteApp = ""
    @ViewState var noteText = ""
    /// The app whose notes Remove is about to delete (asks first).
    @ViewState var removeNotesApp: String?

    var activePane: Pane { pane ?? .general }

    func matches(_ p: Pane) -> Bool {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return q.isEmpty || p.rawValue.lowercased().contains(q) || p.title.lowercased().contains(q) || p.keywords.contains(q)
    }

    var body: some View {
        let _ = state.accent
        HStack(spacing: 0) {
            sidebar
                .frame(width: 214)
                .background(P.surfaceChrome)
            Rectangle().fill(P.hairline).frame(width: 1)
            VStack(spacing: 0) {
                pageHead
                Divider().overlay(P.hairline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        switch activePane {
                        case .general: general
                        case .cloud: CloudAccountsView(state: state)
                        case .localModels: LocalModelsView(state: state)
                        case .safety: safety
                        case .privacy: privacy
                        case .shortcuts: shortcuts
                        case .voice: voice
                        case .about: about
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(P.surface)
                .toggleStyle(CanopySwitch())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(P.action)
        .frame(width: 820, height: 580)
        .onReceive(NotificationCenter.default.publisher(for: SettingsView.selectPaneNotification)) { note in
            if let target = note.object as? Pane { pane = target }
        }
    }

    static let selectPaneNotification = Notification.Name("VoiceStationSelectSettingsPane")

    // MARK: - Sidebar

    var sidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Text("Settings").font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.ink3)
            }
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10)

            // Pill search box matching AI Station Alpha `.settings-find`
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(P.ink3)
                TextField("Find a setting…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(P.ink)
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(P.ink3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Capsule().fill(P.surface))
            .overlay(Capsule().stroke(P.hairlineStrong, lineWidth: 1))
            .padding(.horizontal, 10).padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(Self.navGroups.enumerated()), id: \.offset) { idx, group in
                        let visible = group.panes.filter(matches)
                        if !visible.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                if idx > 0 { Divider().overlay(P.hairline).padding(.bottom, 8) }
                                if let heading = group.title {
                                    Text(heading)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(P.ink3)
                                        .padding(.horizontal, 10).padding(.bottom, 3)
                                }
                                ForEach(visible) { p in navItem(p) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 12)
            }

            Divider().overlay(P.hairline)
            HStack(spacing: 8) {
                HaloMark(size: 16)
                Text("Voice Station").font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.ink2)
                Spacer()
                Text("v\(VoiceStation.version)").font(T.mono).foregroundStyle(P.ink3)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
    }

    func navItem(_ p: Pane) -> some View {
        let active = activePane == p
        return Button { pane = p } label: {
            HStack(spacing: 9) {
                Image(systemName: p.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(active ? P.action : P.ink3)
                    .frame(width: 16)
                Text(p.title)
                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? P.ink : P.ink2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
                .fill(active ? P.surfaceMuted : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    var pageHead: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(activePane.title).font(.system(size: 18, weight: .semibold)).foregroundStyle(P.ink)
                Text(activePane.subtitle).font(T.callout).foregroundStyle(P.ink3).lineLimit(1)
            }
            Spacer(minLength: 8)
            statusTag
        }
        .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 14)
        .background(P.surface)
    }

    var statusTag: some View {
        let (text, tone): (String, StatusTag.Tone) = {
            switch state.status {
            case .connected: return ("Connected", .good)
            case .connecting: return ("Connecting", .warn)
            case .unreachable: return ("Not reachable", .bad)
            case .off: return ("Not connected", .neutral)
            }
        }()
        return StatusTag(text: text, tone: tone, showDot: true)
    }

    // MARK: - General

    var general: some View {
        VStack(alignment: .leading, spacing: 20) {
            stationControls
            appearanceCard
            StationGroupCard(title: "Behaviour") {
                StationFieldRow(label: "Input mode", help: state.mode.note) {
                    ModeSegments(mode: $state.mode, driveAllowed: state.driveConsent).frame(width: 290)
                }
                StationFieldRow(label: "Action speed", help: "Adjust the minimum time between steps. Fast removes the extra delay.") {
                    HStack(spacing: 8) {
                        Text("Careful").font(T.caption).foregroundStyle(P.ink3)
                        Slider(value: $state.speed, in: 0...1, step: 0.5).frame(width: 130)
                            .accessibilityLabel("Speed")
                        Text("Fast").font(T.caption).foregroundStyle(P.ink3)
                    }
                }
                StationFieldRow(label: "Show the companion overlay", help: "Halo marks the target with a ring and centre dot. The status pill shows what Voice Station is doing.") {
                    Toggle("", isOn: $state.showBuddy).labelsHidden().accessibilityLabel("Show the buddy")
                }
                StationFieldRow(label: CursorFollowToggle.title, help: CursorFollowToggle.hint, divider: false) {
                    Toggle("", isOn: $state.followCursor).labelsHidden().accessibilityLabel(CursorFollowToggle.title)
                }
            }

            StationGroupCard(title: "Drawing on screen") {
                StationFieldRow(label: "Let Voice Station draw on my screen",
                                help: "Boxes, arrows, numbered steps, notes and written answers. Esc clears them; click one to dismiss it.") {
                    Toggle("", isOn: $state.drawingOn).labelsHidden().accessibilityLabel("Let Voice Station draw on my screen")
                }
                StationFieldRow(label: "Let the model see its drawings",
                                help: "On: the drawings are in the screenshots, so the model can check where it drew. Private mode never includes them.") {
                    Toggle("", isOn: $state.drawingsVisible).labelsHidden().accessibilityLabel("Let the model see its drawings")
                }
                StationFieldRow(label: "Pointer speed", help: "How fast the companion glides to a target.", divider: false) {
                    StationSegmented(options: [
                        (Theme.Buddy.Speed.slow, "Slow"),
                        (.normal, "Normal"),
                        (.fast, "Fast"),
                    ], selection: $state.cursorSpeed)
                }
            }

            startupCard
            StationGroupCard(title: "Setup") {
                StationFieldRow(label: "Onboarding", help: "Opens the first-run setup from the start. Your settings and consent stay.", divider: false) {
                    Button("Run onboarding again") { state.runOnboarding() }
                        .buttonStyle(SecondaryButton())
                        .accessibilityHint("Opens the first-run setup from the start. Your settings and consent stay.")
                }
            }
        }
    }

    @ViewState private var preferences = ""
    var stationControls: some View {
        StationGroupCard(title: "Voice Station") {
            StationFieldRow(label: "Keep typing after sending", help: "Keep the bar expanded and ready for your next instruction.") {
                Toggle("", isOn: $state.keepFocus).labelsHidden().accessibilityLabel("Keep typing after sending")
            }
            StationFieldRow(label: "Live responsiveness", help: state.usesLocalLive ? "Fast shortens speech pauses and uses smaller images for broad questions. Use Adaptive for fine detail. Applies next session." : "Fast keeps watching for changes at the provider’s active frame rate. This can increase usage. Applies next session.") {
                StationSegmented(options: [(false, "Adaptive"), (true, "Fast")], selection: $state.responsiveLive)
            }
            StationFieldRow(label: "Live time limits", help: "Minutes on this Mac, including muted time. Live ends at halfway for review and again at the limit. Zero turns a limit off.") {
                VStack(alignment: .trailing) {
                    Stepper("5 hours · " + (state.fiveHourLimit == 0 ? "Off" : "\(state.fiveHourLimit) min"),
                            value: $state.fiveHourLimit, in: 0...300, step: 5)
                    Stepper("Week · " + (state.weeklyLimit == 0 ? "Off" : "\(state.weeklyLimit) min"),
                            value: $state.weeklyLimit, in: 0...10080, step: 15)
                }.fixedSize()
            }
            if let started = state.liveStarted {
                StationFieldRow(label: "Live session", help: state.liveDetail ?? "Connected") {
                    VStack(alignment: .trailing) {
                        Text(started, style: .timer).monospacedDigit()
                        if !state.liveUsage.isEmpty { Text(state.liveUsage).font(T.caption) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Custom instructions").foregroundStyle(P.ink)
                TextField("For example, use Apple Mail for email", text: $preferences, axis: .vertical)
                    .lineLimit(2...5).textFieldStyle(.roundedBorder)
                    .onChange(of: preferences) { _, value in preferences = value.prefixScalars(WireLimits.memoryChars) }
                HStack {
                    Text("Sent to the planner and to new Live sessions.").font(T.caption).foregroundStyle(P.ink3)
                    Spacer()
                    Button("Save") { state.instructions = preferences }.disabled(preferences == state.instructions)
                }
            }.padding(16).onAppear { preferences = state.instructions }
        }
    }

    var appearanceCard: some View {
        StationGroupCard(title: "Appearance") {
            StationFieldRow(label: "Theme", help: "Follow macOS or choose a fixed appearance.") {
                StationSegmented(options: Theme.Appearance.allCases.map { ($0, $0.title) }, selection: $state.appearance)
            }
            StationFieldRow(label: "Accent colour", help: "Used for the pointer, highlights and controls.", divider: false) {
                HStack(spacing: 8) {
                    ForEach(Theme.Accent.allCases) { a in
                        let selected = state.accent == a
                        Button { state.accent = a } label: {
                            ZStack {
                                Circle().fill(a.swatch).frame(width: 18, height: 18)
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(P.onAccent)
                                }
                            }
                            .padding(2)
                            .overlay(Circle().stroke(selected ? P.ink : Color.clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                        .help(a.title)
                        .accessibilityLabel("\(a.title) accent")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
    }

    // MARK: - Safety

    var safetyCard: some View {
        StationGroupCard(title: "Confirmations & stop") {
            StationFieldRow(label: "Ask before sending, deleting, paying or entering a password",
                            help: "Off: Voice Station asks only before quitting an app or closing a window or tab.") {
                Toggle("", isOn: $state.confirmRisky).labelsHidden()
                    .accessibilityLabel("Ask before sending, deleting, paying or entering a password")
            }
            StationFieldRow(label: "Countdown",
                            help: "How long a confirmation waits. If you don't choose Now, Voice Station does not do it.") {
                HStack(spacing: 8) {
                    Text("\(state.countdown) s").font(T.monoStrong.monospacedDigit()).foregroundStyle(P.ink)
                    Stepper("", value: $state.countdown, in: 1...10).labelsHidden()
                }
            }
            StationFieldRow(label: "Allow Drive mode",
                            help: "Drive uses your real mouse and keyboard. Press Esc twice to stop.") {
                Toggle("", isOn: $state.driveConsent).labelsHidden().accessibilityLabel("Allow Drive mode")
            }
            StationFieldRow(label: "Emergency stop", help: "Always on across all apps and cannot be remapped.") {
                HStack(spacing: 4) { Keycap(text: "Esc"); Keycap(text: "Esc") }
            }
            StationFieldRow(label: "Pointer tolerance",
                            help: state.pointerTolerance.note + " Used in Drive and Dry-run.", divider: false) {
                StationSegmented(options: PointerTolerance.allCases.map { ($0, $0.title) }, selection: $state.pointerTolerance)
            }
        }
    }

    var safety: some View { safetyCard }

    // MARK: - Privacy

    var privacy: some View {
        VStack(alignment: .leading, spacing: 20) {
            StationGroupCard(title: "What leaves your Mac") {
                StationFieldRow(label: "Screen scope",
                                help: state.captureMode == .screen
                                    ? "Every window on the display streams to the model while Voice Station runs."
                                    : "Only the chosen app's windows are sent; everything else is blacked out.") {
                    StationSegmented(options: [
                        (CaptureMode.screen, "Whole screen"),
                        (.app, "Private: one app"),
                    ], selection: $state.captureMode)
                }
                if state.captureMode == .app {
                    StationFieldRow(label: "App to share", help: state.sendingText + ".") {
                        Picker("", selection: $state.privateApp) {
                            Text("Pick an app").tag("")
                            ForEach(Self.appChoices(state.privateApp), id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden().frame(width: 190)
                    }
                }
                StationFieldRow(label: "Let the model see Voice Station",
                                help: "Off: the buddy, pills and popover are hidden from screen capture.", divider: false) {
                    Toggle("", isOn: $state.letModelSeeVoiceStation).labelsHidden()
                        .accessibilityLabel("Let the model see Voice Station")
                }
                if state.companion.memoryEnabled || (appNotes.answer.enabled && !appNotes.answer.apps.isEmpty) {
                    Divider().overlay(P.hairline)
                    VStack(alignment: .leading, spacing: 6) {
                        if state.companion.memoryEnabled {
                            Text(state.shownRecipients.isEmpty ? Disclosure.memoryLocal : Disclosure.memorySent)
                                .font(T.callout).foregroundStyle(P.ink3)
                        }
                        if appNotes.answer.enabled, !appNotes.answer.apps.isEmpty {
                            Text(Disclosure.appNotesLine(recipient: state.notesRecipient))
                                .font(T.callout).foregroundStyle(P.ink3)
                        }
                    }
                    .padding(.vertical, 10)
                }
            }

            memoryCard
            appNotesCard

            StationGroupCard(title: "Permissions") {
                let granted = state.currentPermissions()
                permissionRow("Screen Recording", granted.screenRecordingWorks) {
                    PermissionsModel.open("Privacy_ScreenCapture")
                }
                permissionRow(ControlPermission.name(), granted.accessibility) {
                    PermissionsModel.open("Privacy_Accessibility")
                }
                if let note = ControlPermission.note() {
                    Text(note).font(T.callout).foregroundStyle(P.ink3).padding(.vertical, 8)
                    Divider().overlay(P.hairline)
                }
                if let stale = InputReadiness.staleGrantNote(granted) {
                    Text(stale).font(T.callout).foregroundStyle(P.warning).padding(.vertical, 8)
                    Divider().overlay(P.hairline)
                }
                permissionRow("Microphone", mic.status == .authorized,
                              button: mic.status == .notDetermined ? "Allow" : "Open", divider: false) {
                    Task { await mic.resolve { PermissionsModel.open("Privacy_Microphone") } }
                }
                .disabled(mic.requesting)
                .onAppear { mic.refresh() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    mic.refresh()
                }
            }
        }
    }

    /// Running apps for the Private mode picker, keeping the saved one listed.
    static func appChoices(_ saved: String) -> [String] {
        var apps = AppState.shareableApps()
        if !saved.isEmpty, !apps.contains(saved) { apps.insert(saved, at: 0) }
        return apps
    }

    func permissionRow(_ name: String, _ ok: Bool, button: String = "Open", divider: Bool = true, action: @escaping () -> Void) -> some View {
        StationFieldRow(label: name, divider: divider) {
            HStack(spacing: 8) {
                StatusTag(text: ok ? "Allowed" : "Not granted", tone: ok ? .good : .neutral, showDot: true)
                Button(button, action: action).buttonStyle(SecondaryButton())
            }
        }
    }

    // MARK: - Shortcuts

    var shortcuts: some View {
        StationGroupCard(title: "Global keys") {
            StationFieldRow(label: "Push to talk (hold)", help: "Listen from any app while held.") {
                ShortcutRecorder(current: state.companion.talk, others: [state.companion.stop, state.companion.open],
                                 clearable: false) { s in
                    if let s { state.companion.talk = s }
                }
            }
            StationFieldRow(label: "Open Voice Station", help: state.openShortcutNote ?? "Show or hide the floating bar from any app. Use ⌘D in the bar for voice.") {
                ShortcutRecorder(current: state.companion.open, others: [state.companion.talk, state.companion.stop],
                                 clearable: true) { s in
                    state.companion.open = s
                }
            }
            StationFieldRow(label: "Stop everything", help: "Esc twice always stops everything and cannot be changed.") {
                Keycap(text: "Esc Esc")
            }
            StationFieldRow(label: "Also stop with", help: "Optional secondary emergency stop key.") {
                ShortcutRecorder(current: state.companion.stop, others: [state.companion.talk, state.companion.open],
                                 clearable: true) { s in
                    state.companion.stop = s
                }
            }
            StationFieldRow(label: "Confirm / cancel", help: state.shortcutNote ?? "Shortcuts macOS already uses are refused.", divider: state.companion.talk != .defaultTalk) {
                HStack(spacing: 6) { Keycap(text: "Return"); Keycap(text: "Esc") }
            }
            if state.companion.talk != .defaultTalk {
                StationFieldRow(label: "Default talk shortcut", divider: false) {
                    Button("Restore ⌃Space") { state.companion.talk = .defaultTalk }.buttonStyle(SecondaryButton())
                }
            }
        }
    }

    // MARK: - Voice

    @ViewState var microphoneList: [AudioInputDevice] = []
    @StateObject private var levelCheck = InputLevelCheck()

    var voice: some View {
        VStack(alignment: .leading, spacing: 20) {
            StationGroupCard(title: "Microphone") {
                StationFieldRow(label: "Input device", help: "Opens while you hold the talk keys, and stays open while Live is on.") {
                    Picker("", selection: Binding(get: { state.companion.microphoneUID ?? "" },
                                                  set: { state.companion.microphoneUID = $0.isEmpty ? nil : $0 })) {
                        Text("System default").tag("")
                        ForEach(microphoneList) { Text($0.name).tag($0.uid) }
                        if let uid = state.companion.microphoneUID, MicrophoneChoice.resolve(uid: uid, in: microphoneList) == nil {
                            Text("Not connected (system default)").tag(uid)
                        }
                    }
                    .labelsHidden().frame(width: 210)
                    .disabled(levelCheck.running)
                }
                if state.usesLocalLive {
                    StationFieldRow(label: "Input level", help: levelCheck.message) {
                        HStack(spacing: 10) {
                            if levelCheck.running {
                                ProgressView(value: levelCheck.level)
                                    .frame(width: 88)
                                    .accessibilityLabel("Microphone level")
                            }
                            Button(levelCheck.running ? "Stop" : "Check microphone") {
                                if levelCheck.running {
                                    levelCheck.stop()
                                } else if MicStreamer.permission == .authorized {
                                    levelCheck.start(device: state.chosenMicrophone,
                                                     process: state.filterLocalMic && state.companion.microphoneUID == nil)
                                } else {
                                    Task { await mic.resolve { PermissionsModel.open("Privacy_Microphone") } }
                                }
                            }
                            .buttonStyle(SecondaryButton())
                            .disabled(state.micOpen && !levelCheck.running)
                        }
                    }
                    .onDisappear { levelCheck.stop() }
                    .onChange(of: state.micOpen) { _, open in if open { levelCheck.stop() } }
                    StationFieldRow(label: "Reduce echo", help: state.companion.microphoneUID == nil
                                    ? "Use macOS voice processing in Local Live. This can change the sound of other apps. Restart Live after changing it."
                                    : "Choose System default above to use macOS voice processing in Local Live.") {
                        Toggle("", isOn: $state.filterLocalMic)
                            .disabled(levelCheck.running || state.live || state.micOpen || state.companion.microphoneUID != nil)
                            .labelsHidden().accessibilityLabel("Reduce echo in Local Live")
                    }
                }
                StationFieldRow(label: "Format", help: "Falls back to system default if unplugged.", divider: false) {
                    Text("24 kHz mono, 40 ms chunks").font(T.mono).foregroundStyle(P.ink3)
                }
            }

            StationGroupCard(title: "Command bar microphone") {
                StationFieldRow(label: "Voice input", help: "Use ⌘D in the bar to switch. Hold the talk shortcut for a single request.") {
                    Picker("Voice input", selection: $state.preferredInput) {
                        Text("Live conversation").tag(ListenMode.live)
                        Text("One request").tag(ListenMode.pushToTalk)
                        Text("Wake phrase").tag(ListenMode.wakePhrase)
                        Text("Open microphone").tag(ListenMode.openMic)
                    }.labelsHidden().frame(width: 182).disabled(state.micOpen || state.live)
                }
                if state.preferredInput == .live && state.usesLocalLive {
                    StationFieldRow(label: "Local Live", help: "Pause between requests. Your model checks the screen each turn. Type while muted or press ⌘D to resume.", divider: false) {
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(state.activePlannerSummary)
                                .lineLimit(3).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                            Text(state.localSpeechLabel).font(T.caption).foregroundStyle(P.ink3)
                        }.frame(width: 212, alignment: .trailing).help(state.activePlannerSummary)
                    }
                } else if state.preferredInput == .live {
                    StationFieldRow(label: "Live model", help: "Requires a provider API key. Live can use a different model from the task planner.") {
                        Picker("Live model", selection: Binding(get: { state.liveProvider }, set: { value in
                            state.liveProvider = value
                            state.applyBrainSettings()
                        })) {
                            Text("Gemini Live").tag(LiveProviders.appDefault)
                            Text("Gemini Duplex").tag("gemini-duplex:gemini-live-duplex-1")
                            Text("OpenAI Realtime").tag("openai-realtime:gpt-realtime-2.1")
                            if ![LiveProviders.appDefault, "gemini-duplex:gemini-live-duplex-1", "openai-realtime:gpt-realtime-2.1"].contains(state.liveProvider) {
                                Text(state.liveProvider).tag(state.liveProvider)
                            }
                        }.labelsHidden().frame(width: 182).disabled(state.live || state.wantsLive)
                    }
                }
                if state.preferredInput == .wakePhrase {
                    StationFieldRow(label: "Wake phrase", help: "Audio is transcribed while listening, including before the phrase.") {
                        TextField(ListenMode.defaultWakePhrase, text: $state.wakePhrase).frame(width: 180).disabled(state.micOpen)
                    }
                }
            }

            StationGroupCard(title: "Speech to text") {
                StationFieldRow(label: state.usesLocalLive ? "Use a Whisper server" : "Voice stays on this Mac",
                                help: "Uses a local Whisper server (\(BrainLaunch.Voice.localURL)) when no downloaded speech model is selected. Supports Local Live.") {
                    Toggle("", isOn: Binding(get: { state.voiceLocal }, set: { on in state.setVoiceLocal(on) })).labelsHidden()
                        .accessibilityLabel(state.usesLocalLive ? "Use a Whisper server" : "Voice stays on this Mac")
                }
                StationFieldRow(label: "Language", help: "Applies to speech to text and tells the model how to read your request.", divider: false) {
                    Picker("", selection: Binding(get: { state.voiceLanguage }, set: { code in
                        state.voiceLanguage = code
                        state.brainSettingsChanged()
                    })) {
                        ForEach(BrainLaunch.Voice.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .labelsHidden().frame(width: 190)
                }
            }

            SpeechRecognitionSection(state: state)

            StationGroupCard(title: "Spoken replies") {
                StationFieldRow(label: "Speak replies", help: "Off by default. Answers are always written on screen; this reads them aloud too.") {
                    Toggle("", isOn: $state.voiceOn).labelsHidden().accessibilityLabel("Speak replies")
                }
                if state.usesLocalLive && state.voiceOn {
                    StationFieldRow(label: "Talk over replies", help: "Headphones only. Speak to interrupt a reply. Enable during Local Live each session. Switching output devices turns this off.") {
                        Toggle("", isOn: Binding(get: { state.headphoneOutput != nil }, set: state.talkOverReplies))
                            .labelsHidden().disabled(!state.live)
                            .accessibilityLabel("Talk over replies with headphones")
                    }
                }
                StationFieldRow(label: "Voice engine", help: state.replyEngine == .system
                                ? "Spoken on this Mac: no key, nothing leaves your computer."
                                : (KeychainStore.has(account: "OPENAI_API_KEY")
                                   ? "Streams via OpenAI using your saved OpenAI key."
                                   : "Needs an OpenAI key (Settings > Cloud & accounts).")) {
                    StationSegmented(options: [
                        (SpeechSettings.Engine.system, "On this Mac"),
                        (.openai, "OpenAI (cloud)"),
                    ], selection: Binding(get: { state.replyEngine }, set: { state.voiceEngine = $0 }))
                        .disabled(!state.voiceOn || state.usesLocalLive)
                        .onChange(of: state.voiceEngine) { _, _ in state.voiceName = "" }
                }
                StationFieldRow(label: "Voice") {
                    Picker("", selection: $state.voiceName) {
                        if state.replyEngine == .system {
                            Text("Auto · " + NaturalVoices.defaultName).tag("")
                            if NaturalVoices.available {
                                Section("Neural · English (US)") {
                                    ForEach(NaturalVoices.options, id: \.id) { voice in
                                        Text(voice.name + " · Neural").tag(voice.id)
                                    }
                                }
                                Divider()
                            }
                            ForEach(SystemSpeech.voices, id: \.id) { v in Text(v.name).tag(v.id) }
                        } else {
                            Text("Default").tag("")
                            ForEach(SpeechSettings.cloudVoices, id: \.self) { Text($0.capitalized).tag($0) }
                        }
                    }
                    .labelsHidden().frame(width: 190)
                    .disabled(!state.voiceOn)
                }
                StationFieldRow(label: "Speech rate") {
                    HStack(spacing: 8) {
                        Text("Slow").font(T.caption).foregroundStyle(P.ink3)
                        Slider(value: $state.voiceRate, in: 0...1).frame(width: 130).accessibilityLabel("Speech rate")
                        Text("Fast").font(T.caption).foregroundStyle(P.ink3)
                    }
                    .disabled(!state.voiceOn)
                }
                let connectedSpeechChoices = state.availableSpecialistChoices(for: .speech)
                if !connectedSpeechChoices.isEmpty {
                    let chosenSpeech = state.specialistSlots[.speech]
                    let activeSpeech = chosenSpeech.flatMap { sel in
                        connectedSpeechChoices.first { $0.connection.id == sel.connectionID && $0.model.id == sel.modelID }
                    }
                    StationFieldRow(
                        label: "Connected TTS model",
                        help: activeSpeech.map { "\($0.connection.name) · \($0.model.displayName)" }
                            ?? "\(connectedSpeechChoices.count) dynamically discovered cloud speech model\(connectedSpeechChoices.count == 1 ? "" : "s") available."
                    ) {
                        HStack(spacing: 6) {
                            Menu(activeSpeech?.model.displayName ?? "Auto") {
                                Button("Auto") { state.clearSpecialistSlot(.speech) }
                                Divider()
                                ForEach(Array(connectedSpeechChoices.enumerated()), id: \.offset) { _, choice in
                                    Button("\(choice.model.displayName) · \(choice.connection.name)") {
                                        state.selectSpecialistSlot(.speech, connectionID: choice.connection.id, modelID: choice.model.id)
                                    }
                                }
                            }
                            .fixedSize()
                        }
                    }
                }
                StationFieldRow(label: "Test voice", help: "Speaks one sample line in the chosen voice.", divider: false) {
                    Button("Play a test reply") { state.playTestReply() }
                        .buttonStyle(SecondaryButton())
                        .disabled(!state.voiceOn)
                        .accessibilityHint("Speaks one sample line in the chosen voice. No microphone needed.")
                }
            }
        }
        .onAppear { microphoneList = state.microphones.inputDevices() }
    }

    // MARK: - Startup, Memory, Notes, About

    @ViewState var showInDock = false
    @ViewState var launchAtLogin = false
    @ViewState var launchNote: String?

    var startupCard: some View {
        StationGroupCard(title: "Startup & updates") {
            StationFieldRow(label: "Open Voice Station at login", help: launchNote ?? "Starts quietly in the menu bar when you sign in.") {
                Toggle("", isOn: Binding(get: { launchAtLogin }, set: { on in
                    state.loginItem.set(on)
                    launchAtLogin = state.loginItem.isOn
                    launchNote = state.loginItem.note
                })).labelsHidden().accessibilityLabel("Open Voice Station at login")
            }
            StationFieldRow(label: "Show in Dock", help: "Click the Dock icon to open Voice Station. Right-click for models, settings and stop controls.") {
                Toggle("", isOn: Binding(get: { showInDock }, set: { show in
                    if NSApp.setActivationPolicy(show ? .regular : .accessory) {
                        showInDock = show
                        state.defaults.set(show, forKey: "showInDock")
                    }
                })).labelsHidden().accessibilityLabel("Show in Dock")
            }
            StationFieldRow(label: "Check for updates once a day",
                            help: "Asks GitHub for a newer signed release and only tells you; nothing downloads without your OK.", divider: false) {
                Toggle("", isOn: $state.updateDaily).labelsHidden().accessibilityLabel("Check for updates once a day")
            }
        }
        .onAppear {
            showInDock = state.defaults.bool(forKey: "showInDock")
            launchAtLogin = state.loginItem.isOn
            launchNote = state.loginItem.note
        }
    }

    @ViewState var memoryContents = MemoryStore.Contents()

    var memoryCard: some View {
        StationGroupCard(title: "Memory") {
            StationFieldRow(label: "Remember my recent tasks and preferences",
                            help: "Kept on this Mac in ~/.voice-station/memory.json. A short summary goes with each request.") {
                Toggle("", isOn: $state.companion.memoryEnabled).labelsHidden()
                    .accessibilityLabel("Remember my recent tasks and preferences")
            }
            if memoryContents.isEmpty {
                StationFieldRow(label: "Stored items", help: "Nothing remembered yet.", divider: false) {
                    Button("Clear memory") {
                        state.clearMemory()
                        memoryContents = state.memory.load()
                    }
                    .buttonStyle(SecondaryButton())
                    .disabled(true)
                }
            } else {
                ForEach(memoryContents.preferences) { e in
                    StationFieldRow(label: "Preference", help: e.text) { EmptyView() }
                }
                ForEach(memoryContents.tasks) { e in
                    StationFieldRow(label: "Task", help: e.text) { EmptyView() }
                }
                StationFieldRow(label: "Reset memory", divider: false) {
                    Button("Clear memory") {
                        state.clearMemory()
                        memoryContents = state.memory.load()
                    }
                    .buttonStyle(SecondaryButton())
                }
            }
        }
        .onAppear { memoryContents = state.memory.load() }
    }

    /// Per-app notes (#143): sent only while that app is the active target.
    var appNotesCard: some View {
        StationGroupCard(title: "Notes for one app") {
            VStack(alignment: .leading, spacing: 6) {
                Text("Instructions the model follows in one app only, such as how to sign emails in Mail. Never turns confirmations off.")
                    .font(T.callout).foregroundStyle(P.ink3)
                Text(Disclosure.appNotesLine(recipient: state.notesRecipient)).font(T.callout).foregroundStyle(P.ink3)
                if !appNotes.answer.enabled {
                    Text("Notes are off in the brain's config (app_notes = false), so none are sent.")
                        .font(T.callout).foregroundStyle(P.warning)
                }
            }
            .padding(.vertical, 12)
            Divider().overlay(P.hairline)

            ForEach(appNotes.answer.appNames, id: \.self) { app in
                StationFieldRow(label: app, help: (appNotes.answer.apps[app] ?? []).joined(separator: " · ")) {
                    Button("Remove") { removeNotesApp = app }
                        .buttonStyle(SecondaryButton())
                        .disabled(appNotes.working)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Picker("App", selection: $noteApp) {
                        Text("Choose a running app").tag("")
                        ForEach(appNotes.choices, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 180)
                    TextField("One line, up to 200 characters", text: $noteText)
                        .textFieldStyle(.plain)
                        .font(T.body)
                        .padding(.horizontal, 9).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).fill(P.surface))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).stroke(P.hairlineStrong, lineWidth: 1))
                    Button("Add note") {
                        appNotes.add(app: noteApp, note: noteText) { ok in if ok { noteText = "" } }
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(appNotes.working || noteApp.isEmpty || noteText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let why = appNotes.error { Text(why).font(T.callout).foregroundStyle(P.danger) }
            }
            .padding(.vertical, 12)
        }
        .confirmationDialog(
            "Remove all notes for \(removeNotesApp ?? "this app")?",
            isPresented: Binding(get: { removeNotesApp != nil }, set: { if !$0 { removeNotesApp = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove all notes", role: .destructive) {
                if let app = removeNotesApp { appNotes.remove(app: app) }
                removeNotesApp = nil
            }
            Button("Cancel", role: .cancel) { removeNotesApp = nil }
        } message: {
            Text("Every note for this app is deleted. This cannot be undone.")
        }
        .onAppear {
            appNotes.refreshChoices()
            appNotes.refresh()
        }
    }

    var about: some View {
        VStack(alignment: .leading, spacing: 20) {
            StationGroupCard(title: "Voice Station") {
                HStack(spacing: 14) {
                    HaloMark(size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Voice Station").font(.system(size: 15, weight: .semibold)).foregroundStyle(P.ink)
                        Text("Version \(VoiceStation.version). Open source, model-agnostic voice & screen agent.")
                            .font(T.callout).foregroundStyle(P.ink3)
                    }
                    Spacer()
                }
                .padding(.vertical, 14)
            }
            StationGroupCard(title: "Something not working?") {
                StationFieldRow(label: "Diagnostic report", help: DiagnosticReport.contents, divider: false) {
                    HStack(spacing: 8) {
                        if let reportNote { StatusTag(text: reportNote, tone: .good) }
                        Button("Copy a report") {
                            reportNote = state.pasteboard.write(state.diagnosticReport()) ? "Copied" : "Could not copy"
                        }
                        .buttonStyle(SecondaryButton())
                    }
                }
            }
        }
    }
}
