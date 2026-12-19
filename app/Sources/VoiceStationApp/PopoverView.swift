import VoiceStationClient
import VoiceStationCore
import SwiftUI

/// Menu-bar popover: ask, pick a mode, watch the steps. Width 360.
/// Styled after AI Station Alpha: flat matte surfaces, 1 px hairlines,
/// bordered status tags (never pastel washes), cobalt accent, and ledger rows.
struct PopoverView: View {
    @ObservedObject var state: AppState
    var openSettings: () -> Void = {}
    var openSettingsPane: ((SettingsView.Pane) -> Void)? = nil
    var openHistory: () -> Void = {}
    /// The tallest the box may be on the screen it opens on
    /// (`CommandBox.maxHeight`); nil for previews and `--shot` renders.
    var maximumHeight: CGFloat?
    @ViewState private var activityHeight: CGFloat = 0
    @FocusState var askFocused: Bool

    /// The controller for the popover or the floating window. AppKit places
    /// the popover from the view's size when the controller is attached, so
    /// the measured size is set first: a size that changed after placing
    /// pushed the box past the screen edge or under the menu bar (#854, #1007).
    func makeController() -> NSHostingController<PopoverView> {
        let host = NSHostingController(rootView: self)
        host.sizingOptions = [.preferredContentSize]
        host.view.setFrameSize(host.preferredContentSize)
        return host
    }

    var body: some View {
        let _ = state.accent
        VStack(spacing: 0) {
            header.padding(.horizontal, 14).padding(.vertical, 11)
            Divider().overlay(P.hairline)
            VStack(spacing: 0) {
                if let note = state.brainNote, state.status != .connected {
                    brainProblem(note).padding(.horizontal, 14).padding(.top, 10)
                }
                if state.status == .connected {
                    sending.padding(.horizontal, 14).padding(.top, 10)
                }
                activeModelStrip.padding(.horizontal, 14).padding(.top, 8)
                if let offer = state.modelOffer {
                    modelOffer(offer).padding(.horizontal, 14).padding(.top, 10)
                }
                askField.padding(.horizontal, 14).padding(.top, 10)
                talkHint.padding(.horizontal, 14).padding(.top, 7)
                if let note = state.talkMovedNote ?? state.shortcutNote {
                    shortcutNotice(note, dismissable: state.talkMovedNote != nil).padding(.horizontal, 14).padding(.top, 7)
                }
                if let note = state.updateNote {
                    updateNotice(note).padding(.horizontal, 14).padding(.top, 7)
                }
                mode.padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 12)
            }
            if maximumHeight != nil {
                // Its natural height until the screen runs out; then only the
                // answer, the steps and Recent scroll, and the controls stay.
                ScrollView {
                    activity.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { activityHeight = $0 }
                }
                .frame(idealHeight: activityHeight, maxHeight: activityHeight)
                .scrollBounceBehavior(.basedOnSize)
            } else {
                activity
            }
            Divider().overlay(P.hairline)
            footer.padding(.horizontal, 14).padding(.vertical, 9)
                .background(P.surfaceChrome)
        }
        .frame(width: 360)
        .frame(maxHeight: maximumHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(P.surface)
    }

    private var activity: some View {
        VStack(spacing: 0) {
            if let a = state.answer {
                Divider().overlay(P.hairline)
                answerCard(a).padding(14)
            }
            if let t = state.current {
                Divider().overlay(P.hairline)
                now(t).padding(14)
            }
            Divider().overlay(P.hairline)
            recent.padding(.horizontal, 14).padding(.vertical, 11)
        }
    }

    var statusTagSpec: (text: String, tone: StatusTag.Tone, pulsing: Bool) {
        switch state.status {
        case .off: return ("Not connected", .neutral, false)
        case .connecting: return ("Connecting", .warn, true)
        case .unreachable: return ("Not reachable", .bad, false)
        case .connected:
            let s = state.menuBarActivity.displayLabel
            switch s {
            case .idle: return ("Ready", .good, false)
            case .listening, .thinking, .working: return (s.word, .accent, true)
            case .waiting, .paused: return (s.word, .warn, false)
            case .error: return (s.word, .bad, false)
            case .done: return (s.word, .good, false)
            }
        }
    }

    /// Why the brain is not there, in plain words, with a retry.
    func brainProblem(_ note: String) -> some View {
        let failed: Bool = { if case .unreachable = state.status { return true }; return false }()
        return HStack(alignment: .top, spacing: 8) {
            if failed {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 12, weight: .semibold)).foregroundStyle(P.danger)
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(note).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            if failed { Button("Retry") { state.connect() }.buttonStyle(LinkButton(color: P.action)) }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).fill(P.surfaceSubtle))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
            .stroke(failed ? P.danger : P.hairline, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    /// The selected model cannot do real work (the Demo model, or no key):
    /// say so plainly and offer one click to a model that can.
    func modelOffer(_ offer: ModelChoice.Offer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 12, weight: .semibold)).foregroundStyle(P.warning)
                Text(offer.note).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) {
                Button(offer.title) { if !state.acceptModelOffer() { openSettings() } }.buttonStyle(PrimaryButton())
                if offer.provider != nil {
                    Button("Other models") { openSettings() }.buttonStyle(LinkButton(color: P.ink2))
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.surfaceSubtle))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.warning, lineWidth: 1))
    }

    /// Active planner indicator (cloud API connection or local GGUF/MLX engine) with 1-click jump to Settings.
    var activeModelStrip: some View {
        HStack(spacing: 7) {
            Image(systemName: state.activePlannerIsLocal ? "cpu" : "cloud")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(state.activePlannerIsLocal ? P.success : P.action)
            Text(state.activePlannerSummary)
                .font(T.caption)
                .foregroundStyle(P.ink2)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Button("Local LLM") {
                if let jump = openSettingsPane { jump(.localModels) } else { openSettings() }
            }
            .buttonStyle(LinkButton(color: P.action))
            Text("·").font(T.caption).foregroundStyle(P.ink3)
            Button("APIs") {
                if let jump = openSettingsPane { jump(.cloud) } else { openSettings() }
            }
            .buttonStyle(LinkButton(color: P.ink2))
        }
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).fill(P.surfaceSubtle))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).stroke(P.hairline, lineWidth: 1))
    }

    /// What streams, and to whom, while connected.
    var sending: some View {
        HStack(spacing: 6) {
            Circle().fill(state.menuBarActivity.isActive ? P.action : P.success).frame(width: 6, height: 6)
            Text(state.sendingText).font(T.callout).foregroundStyle(P.ink3).lineLimit(2)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    var header: some View {
        let tag = statusTagSpec
        return HStack(spacing: 8) {
            HaloMark(size: 20)
            Text("Voice Station").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.ink)
            Spacer()
            StatusTag(text: tag.text, tone: tag.tone, showDot: true, pulsing: tag.pulsing)
                .accessibilityElement(children: .combine)
            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(P.ink3)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    var askField: some View {
        HStack(spacing: 8) {
            Button { state.listening ? state.stopListening() : state.startListening() } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(state.listening ? P.action : P.surface)
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(state.listening ? Color.clear : P.action, lineWidth: 1.2)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(state.listening ? P.onAccent : P.action)
                }
                .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.listening ? "Stop listening" : "Talk")
            .help("Talk: hold \(state.companion.talk.display)")
            TextField("Ask Voice Station to do something", text: $state.draft)
                .textFieldStyle(.plain)
                .font(T.body)
                .foregroundStyle(P.ink)
                .focused($askFocused)
                .onSubmit { state.ask(state.draft) }
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(P.surfaceSubtle))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(askFocused || state.listening ? P.action : P.hairlineStrong,
                    lineWidth: askFocused || state.listening ? 1.5 : 1))
    }

    /// The talk shortcut, in words, right under the field, plus the instant commands.
    var talkHint: some View {
        HStack(spacing: 6) {
            Text("Hold").font(T.caption).foregroundStyle(P.ink3)
            Keycap(text: state.companion.talk.display)
            Text("to talk").font(T.caption).foregroundStyle(P.ink3)
            Spacer(minLength: 4)
            Text("Instant: \u{201C}scroll down\u{201D}").font(T.caption).foregroundStyle(P.ink3).lineLimit(1)
                .help("Instant commands need no model: " + VoiceStation.instantExamples.joined(separator: ", "))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Talk shortcut: hold \(state.companion.talk.words), from any app")
    }

    /// Under the talk hint: the shortcut was changed for this Mac, or the
    /// chosen one is held by macOS or another app (also in Settings > Shortcuts).
    func shortcutNotice(_ note: String, dismissable: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "keyboard").font(.system(size: 11)).foregroundStyle(P.warning)
            Text(note).font(T.caption).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if dismissable {
                Button("OK") { state.talkMovedNote = nil }.buttonStyle(LinkButton(color: P.action))
            } else {
                Button("Change") { openSettings() }.buttonStyle(LinkButton(color: P.action))
            }
        }
    }

    /// The opt-in daily check found a newer release: it only tells, the user downloads.
    func updateNotice(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "arrow.down.circle").font(.system(size: 11)).foregroundStyle(P.action)
            Text(note).font(T.caption).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Download…") { state.openUpdate() }.buttonStyle(LinkButton(color: P.action))
            Button("Later") { state.updateNote = nil }.buttonStyle(LinkButton())
        }
        .accessibilityElement(children: .contain)
    }

    /// Live: always-on voice + screen session.
    var liveToggle: some View {
        Toggle(isOn: Binding(get: { state.live }, set: { state.setLive($0) })) {
            HStack(spacing: 8) {
                Circle().fill(state.live ? P.action : P.hairlineStrong).frame(width: 6, height: 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.usesLocalLive ? "Local Live" : "Live mode").font(.system(size: 12.5, weight: .medium)).foregroundStyle(P.ink)
                    Text(state.live ? (state.liveDetail ?? "Listening and watching") : (state.usesLocalLive ? state.localSpeechLabel : "Talk while it watches and acts"))
                        .font(T.caption).foregroundStyle(P.ink3).lineLimit(1)
                }
            }
        }
        .toggleStyle(CanopySwitch())
        .accessibilityLabel(state.usesLocalLive ? "Local Live" : "Live mode")
    }

    var mode: some View {
        VStack(alignment: .leading, spacing: 8) {
            liveToggle.padding(.bottom, 2)
            ModeSegments(mode: $state.mode, driveAllowed: state.driveConsent)
            Text(state.activePlanner == .builtin && BrainLaunch.provider(named: state.provider).scripted && state.mode != .guide
                 ? "The Demo model always runs as a dry run (or Guide): it plans and clicks nothing."
                 : state.mode.note).font(T.callout).foregroundStyle(P.ink3)
                .animation(Theme.Motion.snappy, value: state.mode)
        }
    }

    /// The latest answer in words: copy it, or type it into the field you were in.
    func answerCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(text: state.answerIsProblem ? "What happened" : "Answer",
                          trailing: AnyView(Button("Dismiss") { state.answer = nil }.buttonStyle(LinkButton(color: P.ink3))))
            VStack(alignment: .leading, spacing: 10) {
                Text(text).font(T.body).foregroundStyle(P.ink).lineLimit(6).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Button("Copy") { state.copyAnswer() }.buttonStyle(SecondaryButton())
                    if !state.answerIsProblem {  // an error is for reading, never for typing into an app
                        Button("Insert") { state.insertAnswer() }.buttonStyle(SecondaryButton())
                            .help("Types the answer into the field you were in, through the safety checks, in the current mode.")
                    } else {
                        Button("Copy a report") { state.copyReport() }.buttonStyle(SecondaryButton())
                            .help(DiagnosticReport.contents)
                    }
                    Spacer()
                    if let note = state.answerNote { Text(note).font(T.caption).foregroundStyle(P.ink3) }
                }
            }
            .padding(11)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.surfaceSubtle))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .stroke(state.answerIsProblem ? P.danger : P.hairline, lineWidth: 1))
        }
    }

    func now(_ t: TaskRecord) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(text: "Now",
                              trailing: AnyView(Text(elapsed(t.duration)).font(T.mono.monospacedDigit()).foregroundStyle(P.ink3)))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text(t.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.ink).lineLimit(1)
                        Spacer()
                        Button { state.stop() } label: {
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 1.5).fill(P.danger).frame(width: 6.5, height: 6.5)
                                Text("Stop").font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.danger)
                            }
                            .padding(.horizontal, 8).frame(height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(P.surface))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(P.danger, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Stop task")
                    }
                    .padding(.horizontal, 11).padding(.vertical, 8)
                    .background(P.surface)
                    Divider().overlay(P.hairline)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(t.steps.enumerated()), id: \.1.id) { idx, s in
                            stepRow(s, time: ctx.date.timeIntervalSinceReferenceDate)
                                .transition(.move(edge: .top).combined(with: .opacity))
                            if idx < t.steps.count - 1 {
                                Divider().overlay(P.hairline).padding(.leading, 32)
                            }
                        }
                    }
                    .padding(.horizontal, 11).padding(.vertical, 3)
                }
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.surfaceSubtle))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.hairline, lineWidth: 1))
                .animation(Theme.Motion.soft, value: t.steps)
            }
        }
    }

    func stepRow(_ s: Step, time: Double) -> some View {
        HStack(spacing: 8) {
            StepGlyph(status: s.status, time: time)
            Text(s.text)
                .font(s.status == .active || s.status == .waiting ? .system(size: 12.5, weight: .semibold) : .system(size: 12.5))
                .foregroundStyle(s.status == .todo ? P.ink3 : (s.status == .done ? P.ink2 : P.ink))
                .lineLimit(1)
            Spacer()
            if s.status == .waiting {
                Text("in \(state.countdown) s").font(T.mono.monospacedDigit()).foregroundStyle(P.warning)
            } else if s.totalMs > 0 {
                Text(String(format: "%.1f s", s.totalMs / 1000)).font(T.mono.monospacedDigit()).foregroundStyle(P.ink3)
            }
        }
        .frame(height: 26)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(s.status.rawValue), \(String(format: "%.1f", s.totalMs / 1000)) seconds")
    }

    var recent: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(text: "Recent", trailing: AnyView(Button("See all", action: openHistory).buttonStyle(LinkButton(color: P.action))))
            if state.recent.isEmpty {
                Text("Nothing yet. Ask for something above.").font(T.callout).foregroundStyle(P.ink3).frame(height: 26)
            }
            ForEach(Array(state.recent.enumerated()), id: \.1.id) { idx, t in
                HStack(spacing: 8) {
                    Circle().fill(t.landed ? P.success : P.danger).frame(width: 6, height: 6)
                    Text(t.title).font(.system(size: 12.5)).foregroundStyle(P.ink).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(formatDuration(t.duration)).font(T.mono.monospacedDigit()).foregroundStyle(P.ink3)
                    Text(ago(t.started)).font(T.caption).foregroundStyle(P.ink3).frame(width: 30, alignment: .trailing)
                }
                .frame(height: 28)
                .accessibilityElement(children: .combine)
                if idx < state.recent.count - 1 { Divider().overlay(P.hairline) }
            }
        }
    }

    var footer: some View {
        HStack(spacing: 14) {
            Button("History", action: openHistory).buttonStyle(LinkButton(color: P.ink2))
            Button("Settings", action: openSettings).buttonStyle(LinkButton(color: P.ink2))
            Spacer(minLength: 0)
            CursorFollowToggle(isOn: $state.followCursor).foregroundStyle(P.ink2)
            Button("Quit") { NSApp.terminate(nil) }.buttonStyle(LinkButton(color: P.ink3))
        }
    }

    func elapsed(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 3600 { return "\(max(1, Int(s / 60))) m" }
        if s < 86400 { return "\(Int(s / 3600)) h" }
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f.string(from: d)
    }
}
