import AppKit
import Combine
import SwiftUI
import VoiceStationClient
import VoiceStationCore

/// Only elapsed times for the current Local Live session. No audio or text.
struct LocalReplyTiming {
    private var taskID: String?
    private var started: TimeInterval?
    private(set) var draftSeconds: TimeInterval?
    private(set) var seconds: TimeInterval?
    private var pendingVoice: (id: String, start: TimeInterval)?
    private(set) var voiceSeconds: TimeInterval?
    private var recentAnswers: [TimeInterval] = []
    var sampleCount: Int { recentAnswers.count }
    var median: TimeInterval? {
        guard !recentAnswers.isEmpty else { return nil }
        let sorted = recentAnswers.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }

    mutating func playback(id: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let pendingVoice, id == pendingVoice.id else { return }
        voiceSeconds = max(0, now - pendingVoice.start)
        self.pendingVoice = nil
    }

    mutating func update(id: String, state: String, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if state == "active" {
            guard taskID != id else { return }
            taskID = id
            started = now
            draftSeconds = nil
            seconds = nil
            pendingVoice = (id, now)
            voiceSeconds = nil
        } else if taskID == id {
            if state != "done" || seconds == nil { pendingVoice = nil }
            if seconds == nil { draftSeconds = nil }
            started = nil
            taskID = nil
        }
    }

    mutating func draft(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let started, draftSeconds == nil else { return }
        draftSeconds = max(0, now - started)
    }

    mutating func answer(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let started else { return }
        let duration = max(0, now - started)
        seconds = duration
        recentAnswers.append(duration)
        if recentAnswers.count > 20 { recentAnswers.removeFirst() }
        self.started = nil
    }
}

/// Snap on release instead of restoring absolute coordinates on a different monitor.
enum BarPosition: Int, CaseIterable {
    case left, center, right

    static func closest(to x: CGFloat, in screen: CGRect) -> Self {
        let fraction = (x - screen.minX) / max(1, screen.width)
        return fraction < 0.33 ? .left : fraction > 0.67 ? .right : .center
    }

    func frame(in visible: CGRect, expanded: Bool) -> CGRect {
        let width = min(expanded ? 382 : 187, max(1, visible.width - 24))
        let height: CGFloat = expanded ? 46 : 36
        let x: CGFloat
        switch self {
        case .left: x = visible.minX + 12
        case .center: x = visible.midX - width / 2
        case .right: x = visible.maxX - width - 12
        }
        return CommandBox.clamped(CGRect(x: x.rounded(), y: visible.maxY - height - 9,
                                         width: width, height: height), to: visible)
    }
}

final class StationPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var toggleVoice: () -> Void = {}
    var minimizeBar: () -> Void = {}
    override func sendEvent(_ event: NSEvent) {
        if InjectedInput.isOurs(event.cgEvent) { return }
        if event.type == .keyDown {
            if event.keyCode == 2, event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command {
                if !event.isARepeat { toggleVoice() }
                return
            }
            if event.keyCode == 53 { minimizeBar(); return }
        }
        super.sendEvent(event)
    }
}

final class StationBarController: NSObject, ObservableObject, NSWindowDelegate {
    let state: AppState
    let panel = StationPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
    @Published var expanded = true
    @Published var focusRequest = 0
    var settings: (SettingsView.Pane) -> Void = { _ in }
    var details: () -> Void = {}
    var history: () -> Void = {}
    private var screen: NSScreen?
    private var startOrigin: CGPoint?
    private var pointerOrigin = CGPoint.zero
    private var foldJob: DispatchWorkItem?
    private var position: BarPosition {
        get { BarPosition(rawValue: state.defaults.object(forKey: "barPosition") as? Int ?? 1) ?? .center }
        set { state.defaults.set(newValue.rawValue, forKey: "barPosition") }
    }

    init(state: AppState) {
        self.state = state
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.sharingType = .none
        panel.title = "Voice Station"
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        panel.toggleVoice = { [weak self] in self?.voice() }
        panel.minimizeBar = { [weak self] in self?.hide() }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func open() {
        // AppKit creates an empty content view for a new panel.
        if !(panel.contentView is NSHostingView<StationBar>) {
            let host = NSHostingView(rootView: StationBar(state: state, controller: self))
            host.sizingOptions = []
            panel.contentView = host
        }
        state.overlay.model.barPresented = true
        screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        expand(focus: true)
    }

    func hide() {
        foldJob?.cancel()
        state.overlay.model.barPresented = false
        panel.orderOut(nil)
    }

    @objc func screenChanged() {
        guard panel.isVisible else { return }
        screen = panel.screen ?? NSScreen.main
        layout(animated: false)
    }

    private func layout(animated: Bool) {
        guard let screen = screen ?? NSScreen.main else { return }
        let target = position.frame(in: screen.visibleFrame, expanded: expanded)
        if animated && !Theme.Motion.reduce && panel.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
            }
        } else { panel.setFrame(target, display: true) }
        panel.invalidateShadow()
    }

    func drag(_ translation: CGSize, ended: Bool) {
        foldJob?.cancel()
        let start = startOrigin ?? panel.frame.origin
        let point = NSEvent.mouseLocation
        if startOrigin == nil {
            pointerOrigin = CGPoint(x: point.x - translation.width, y: point.y + translation.height)
        }
        startOrigin = start
        panel.setFrameOrigin(CGPoint(x: start.x + point.x - pointerOrigin.x, y: start.y + point.y - pointerOrigin.y))
        if ended {
            startOrigin = nil
            screen = panel.screen ?? NSScreen.main
            if let screen { position = .closest(to: panel.frame.midX, in: screen.visibleFrame) }
            layout(animated: true)
        }
    }

    func expand(focus: Bool) {
        foldJob?.cancel()
        expanded = true
        layout(animated: true)
        if focus {
            panel.makeKeyAndOrderFront(nil)
            focusRequest &+= 1
        } else { panel.orderFrontRegardless() }
    }

    func windowDidResignKey(_ notification: Notification) { foldSoon() }

    func foldSoon() {
        foldJob?.cancel()
        let job = DispatchWorkItem { [weak self] in
            guard let self, self.panel.isVisible, self.startOrigin == nil, self.state.draft.isEmpty,
                  !self.state.keepFocus, self.state.micOpen || self.state.live || self.state.current != nil else { return }
            guard self.expanded else { return }
            self.expanded = false
            self.panel.resignKey()
            self.layout(animated: true)
        }
        foldJob = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.65, execute: job)
    }

    func voice() {
        if state.allowancePrompt != nil { state.acknowledgeAllowance() }
        state.toggleVoice()
        if state.micOpen { foldSoon() }
        else { expand(focus: true) }
    }

    func send() {
        if state.allowancePrompt != nil, state.canExtend {
            state.acknowledgeAllowance()
            return
        }
        guard !state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        state.answer = nil
        state.answerIsProblem = false
        state.ask(state.draft)
        if state.draft.isEmpty && !state.keepFocus {
            panel.resignKey()
            foldSoon()
        }
    }
}

struct StationBar: View {
    @ObservedObject var state: AppState
    @ObservedObject var controller: StationBarController
    @FocusState private var editing: Bool
    @ViewState private var hovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var still

    private var active: Bool { !state.pendingText.isEmpty || state.micOpen || state.live || state.current != nil || [.working, .thinking, .waiting].contains(state.label) }
    private var hasText: Bool { !state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var status: String {
        if let warning = state.allowancePrompt ?? state.usageNotice { return warning }
        if !state.localPreview.isEmpty { return state.localPreview }
        if state.yieldedControl { return "You took over" }
        if state.answerIsProblem, let problem = state.answer { return problem }
        if state.status == .connecting { return "Connecting…" }
        if case .unreachable(let why) = state.status { return why }
        if let starting = state.localVoiceStartup { return starting }
        if !state.localReading.isEmpty { return "Quick read · " + state.localReading }
        if state.silentLocalInput && state.current == nil { return "No input signal · Check microphone mute" }
        if state.followingScreen && state.current == nil && state.localReplyDraft.isEmpty {
            return state.caption.isEmpty ? "Following screen changes" : "Following · " + state.caption
        }
        if let name = state.watchedLabel { return "Watching for “\(name)”" }
        if !state.localReplyDraft.isEmpty { return state.localReplyDraft + "…" }
        if let task = state.current { return task.steps.first(where: { $0.status == .waiting })?.text ?? task.title }
        if state.liveMuted { return "Microphone off" }
        if state.unclearLocalInput && state.live { return "Loud input · Move closer to the mic" }
        if state.handsFree == .wakePhrase { return state.wakePhrase }
        if state.micOpen {
            if state.live && state.liveStarted == nil { return "Connecting…" }
            return state.live && state.usesLocalLive ? "Local Live" : "Listening"
        }
        if let answer = state.answer { return answer }
        return state.label.word.isEmpty ? "Control computer" : state.label.word
    }
    private var prompt: String {
        if state.allowancePrompt != nil || state.usageNotice != nil { return status }
        if !state.localPreview.isEmpty { return state.localPreview }
        if state.answerIsProblem || state.yieldedControl || state.current != nil || state.watchedLabel != nil || state.followingScreen
            || !state.localReplyDraft.isEmpty || !state.localReading.isEmpty || state.status == .connecting { return status }
        if let starting = state.localVoiceStartup { return starting }
        if state.handsFree == .wakePhrase && state.caption.isEmpty { return state.wakePhrase }
        if case .unreachable = state.status { return status }
        if let answer = state.answer, !state.micOpen { return answer }
        if state.micOpen { return state.caption.isEmpty ? "Talk or type" : state.caption }
        if state.liveMuted { return "Type a follow-up" }
        if state.effectiveMode == .guide { return "Ask for guidance" }
        if state.effectiveMode == .dryRun { return "Preview a task" }
        return "Control computer"
    }

    var body: some View {
        Group {
            if controller.expanded { editor }
            else { compact }
        }
        .padding(.horizontal, controller.expanded ? 8 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .background { glass }
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.05),
            .black.opacity(0.14), .white.opacity(0.4)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .contentShape(Capsule())
        .onHover { inside in
            hovered = inside
            if inside && !controller.expanded { controller.expand(focus: false) }
            else if !inside && !editing { controller.foldSoon() }
        }
        .animation(still ? nil : .easeInOut(duration: 0.17), value: state.micOpen)
        .animation(still ? nil : .easeOut(duration: 0.14), value: hovered)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification, object: controller.panel)) { _ in
            editing = true
        }
        .onChange(of: controller.focusRequest) { _, _ in editing = true }
        .onChange(of: controller.expanded) { _, expanded in if !expanded { editing = false } }
        .onChange(of: state.micOpen) { _, open in if open { controller.foldSoon() } }
        .onChange(of: active) { _, on in
            if !on && controller.panel.isVisible { controller.expand(focus: false) }
        }
        .contextMenu { menu }
        .help(status + "\n" + state.sendingText)
    }

    @ViewBuilder private var glass: some View {
        let dark = scheme == .dark
        let blue = state.micOpen
        let top = Color(nsColor: NSColor(hex: blue ? (dark ? 0x365675 : 0x365877) : (dark ? 0x344650 : 0x3D535D)))
        let bottom = Color(nsColor: NSColor(hex: blue ? (dark ? 0x484E7A : 0x455475) : (dark ? 0x46484F : 0x52565F)))
        ZStack {
            if !opaque { VisualEffect(material: .hudWindow) }
            LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom).opacity(opaque ? 1 : (dark ? 0.80 : 0.90))
            if blue {
                RadialGradient(colors: [.indigo.opacity(0.22), .clear], center: UnitPoint(x: 0.7, y: 1), startRadius: 0, endRadius: 100)
            }
            Capsule().strokeBorder(.white.opacity(0.26), lineWidth: 2).blur(radius: 2)
        }
    }

    private var editor: some View {
        HStack(spacing: 4) {
            ZStack {
                if hovered {
                    icon("xmark", "Minimise", size: 20) { controller.hide() }
                } else { Color.clear.frame(width: 6) }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(move)
            TextField("", text: $state.draft)
                .font(.system(size: 16, weight: .medium))
                .textFieldStyle(.plain)
                .overlay(alignment: .leading) {
                    if state.draft.isEmpty {
                        Text(prompt).font(.system(size: 16, weight: .medium)).lineLimit(1)
                            .minimumScaleFactor(state.localPreview.isEmpty ? 1 : 0.85)
                            .truncationMode(state.localPreview.isEmpty && state.localReplyDraft.isEmpty ? .tail : .head)
                            .foregroundStyle(.white.opacity(0.96)).allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityHint(prompt)
                .environment(\.colorScheme, .dark)
                .focused($editing)
                .accessibilityLabel("Voice Station request")
                .onSubmit { controller.send() }
                .onTapGesture { controller.expand(focus: true) }
                .onAppear { editing = controller.panel.isKeyWindow }
                .layoutPriority(1)
            if hovered && !hasText {
                Menu { menu } label: { Image(systemName: "ellipsis").frame(width: 22, height: 24) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("Voice Station options")
            }
            followButton
            if state.micOpen {
                Button(action: controller.voice) { SoundMeter(model: state.overlay.model) }
                    .buttonStyle(BarButton()).help("Mute microphone (⌘D)").accessibilityLabel("Mute microphone")
            } else {
                icon(state.liveMuted ? "mic.slash" : "mic", state.liveMuted ? "Unmute microphone (⌘D)" : (state.usesLocalLive && state.preferredInput == .live ? "Start Local Live (⌘D)" : "Start voice (⌘D)"), size: 28, action: controller.voice)
            }
            if state.allowancePrompt != nil && state.canExtend {
                icon("play.fill", "Acknowledge Live usage and continue typing", size: 26) { state.acknowledgeAllowance() }
            } else if state.yieldedControl && !hasText {
                icon("play.fill", "Continue from the current screen", size: 26) {
                    state.draft = "Continue the interrupted request from the current screen. Check what is already done first."
                    controller.send()
                }
            }
            if hasText && !(state.allowancePrompt != nil && state.canExtend) { icon("arrow.up", "Send", filled: true, action: controller.send) }
            if active { stop }
        }
        .overlay(alignment: .top) {
            // Reserve the rim as a drag handle. Text selection stays native.
            Color.clear.frame(height: 8).contentShape(Rectangle()).gesture(move)
        }
    }

    private var followButton: some View {
        Toggle(isOn: $state.followCursor) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    Image(systemName: "cursorarrow")
                    Text("Follow")
                }.fixedSize()
                Image(systemName: "cursorarrow")
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(state.followCursor ? Color(nsColor: NSColor(hex: 0x2545A1)) : .white)
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(state.followCursor ? .white : Color.white.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 0.8))
            .contentShape(Capsule())
        }
        .toggleStyle(.button).buttonStyle(BarButton())
        .layoutPriority(2)
        .accessibilityLabel(CursorFollowToggle.title)
        .accessibilityHint(CursorFollowToggle.hint)
        .help(state.followCursor ? "Stop following my cursor and park Halo" : "Follow my cursor when idle")
    }

    private var compact: some View {
        HStack(spacing: 6) {
            Button { controller.expand(focus: true) } label: {
                HStack(spacing: 7) {
                    Circle().fill(RadialGradient(colors: [.white, Color(red: 0.55, green: 0.76, blue: 1), .indigo],
                        center: .topLeading, startRadius: 1, endRadius: 23)).frame(width: 22, height: 22)
                        .overlay(Circle().stroke(.white.opacity(0.42), lineWidth: 0.8))
                    Text(status).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        .truncationMode(state.localPreview.isEmpty && state.localReplyDraft.isEmpty ? .tail : .head)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain).simultaneousGesture(move)
            stop
        }
    }

    private var stop: some View {
        icon("stop.fill", "Stop task and microphone", size: controller.expanded ? 30 : 24, filled: true) {
            state.stop()
            controller.expand(focus: false)
        }
    }

    private var move: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { controller.drag($0.translation, ended: false) }
            .onEnded { controller.drag($0.translation, ended: true) }
    }

    private func icon(_ symbol: String, _ label: String, size: CGFloat = 30, filled: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: symbol == "stop.fill" || size == 20 ? 11 : 16, weight: .medium))
                .foregroundStyle(filled ? Color(nsColor: NSColor(hex: 0x425D78)) : .white)
                .frame(width: size, height: size)
                .background(filled ? Color.white : Color.clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(BarButton()).accessibilityLabel(label).help(label)
    }

    @ViewBuilder private var menu: some View {
        Text(state.sendingText)
        if let started = state.liveStarted {
            Text((state.usesLocalLive ? "Local Live since " : "Live since ") + started.formatted(date: .omitted, time: .shortened))
        }
        Toggle(CursorFollowToggle.title, isOn: $state.followCursor)
        Button("Task details") { controller.details() }
        Button("History") { controller.history() }
        Divider()
        ForEach(InputMode.allCases, id: \.self) { mode in
            Button { state.mode = mode } label: {
                Label(mode.rawValue.capitalized, systemImage: mode == state.mode ? "checkmark" : "circle")
            }.disabled(mode == .drive && !state.driveConsent)
        }
        Button("Control permissions…") { controller.settings(.safety) }
        Divider()
        if !state.liveUsage.isEmpty { Text(state.liveUsage) }
        if state.live && state.usesLocalLive, let draft = state.localReplyTiming.draftSeconds {
            Text("Task start to first words · \(draft.formatted(.number.precision(.fractionLength(2)))) s")
        }
        if state.live && state.usesLocalLive, let seconds = state.localReplyTiming.seconds {
            Text("Task start to first answer · \(seconds.formatted(.number.precision(.fractionLength(2)))) s")
        }
        if state.live && state.usesLocalLive, let voice = state.localReplyTiming.voiceSeconds {
            Text("Task start to neural playback · \(voice.formatted(.number.precision(.fractionLength(2)))) s")
        }
        if state.live && state.usesLocalLive, state.localReplyTiming.sampleCount >= 3, let median = state.localReplyTiming.median {
            Text("Median of last \(state.localReplyTiming.sampleCount) answers · \(median.formatted(.number.precision(.fractionLength(2)))) s")
        }
        if state.live && state.usesLocalLive && !state.liveMuted {
            Button("Restart microphone") { state.restartLocalInput() }
                .disabled(!state.canRestartLocalInput)
        }
        if state.live && state.usesLocalLive && state.liveVoice {
            Toggle("Talk over replies (headphones)", isOn: Binding(
                get: { state.headphoneOutput != nil }, set: state.talkOverReplies))
        }
        if state.followingScreen {
            Button("Stop following screen changes") { state.session?.setScreenFollowing(false) }
        } else if state.live && state.usesLocalLive && state.effectiveMode == .guide && !state.liveMuted {
            Button("Follow screen changes for 2 minutes") { state.session?.setScreenFollowing(true) }
                .disabled(state.current != nil || state.localVoiceStartup != nil)
            Button("Keep following after questions for 2 minutes") {
                state.session?.setScreenFollowing(true, throughQuestions: true)
            }
            .disabled(state.current != nil || state.localVoiceStartup != nil)
        }
        if let name = state.watchedLabel {
            Button("Stop watching for “\(name)”") { state.session?.dismissLocalPreview() }
        }
        if state.live && state.usesLocalLive && state.effectiveMode == .guide {
            Button("Start fresh conversation") {
                if state.session?.resetLocalConversation() == true {
                    state.caption = ""
                    state.localReplyTiming = LocalReplyTiming()
                    state.overlay.model.clearInk()
                    state.overlay.drawing.store.clear(byUser: true)
                }
            }
            .disabled(state.current != nil || state.localVoiceStartup != nil)
            .help("Clear this conversation and screen comparisons. Saved history and preferences stay in place.")
        }
        if state.live { Button("End live session") { state.setLive(false) } }
        Button("Clear annotations") {
            state.session?.dismissLocalPreview()
            state.overlay.model.clearInk()
            state.overlay.drawing.store.clear(byUser: true)
        }
        Button("Voice settings…") { controller.settings(.voice) }
        Button("Settings…") { controller.settings(.general) }
        Button("Minimise") { controller.hide() }
    }
}

private struct BarButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed && !Theme.Motion.reduce ? 0.92 : 1)
    }
}

/// Isolate the high frequency meter from the text field and its selection.
private struct SoundMeter: View {
    @ObservedObject var model: BuddyModel
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<4) { i in
                Capsule().fill(.white).frame(width: 2.2, height: 3 + CGFloat(model.micLevel) * [11, 20, 16, 9][i])
            }
        }
        .frame(width: 30, height: 30).contentShape(Rectangle())
    }
}
