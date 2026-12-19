import VoiceStationClient
import VoiceStationCore
import SwiftUI

/// Step 3, Voice: the talk shortcut, then speech to text. The on-device
/// models use the installer from Settings > Voice (`SpeechModels`): size,
/// installed state, the recommended default, download progress and Cancel.
/// Nothing downloads until the user picks a model, and nothing is bundled in
/// the DMG; every file is checked against its SHA-256 by the brain before it
/// counts. Local Live defaults to Apple's built-in recognizer.
extension OnboardingView {
    @ViewBuilder var voiceStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            if state.usesLocalLive && state.preferredInput == .live {
                HStack(spacing: 10) {
                    OBKeycap(text: "⌘ D")
                    Text("Start or mute Local Live in the bar").font(.system(.title3, weight: .semibold)).foregroundStyle(OB.ink)
                }
                .accessibilityElement(children: .ignore)
                .obLabel("Command D in the bar starts or mutes Local Live.")
            } else {
                talkShortcut
            }
            speechModelList

            replyControls
        }
        .onAppear { if !isStatic { speech.refresh() } }
    }

    var talkShortcut: some View {
        HStack(spacing: 10) {
            Text("Hold").font(.system(.title3, weight: .semibold)).foregroundStyle(OB.ink)
            if state.companion.talk == .defaultTalk {
                OBKeycap(text: "⌃ control")
                Text("+").font(.title3).foregroundStyle(OB.ink2)
                OBKeycap(text: "space")
            } else {
                OBKeycap(text: state.companion.talk.display)
            }
            Text("to talk, in any app.").font(.system(.title3, weight: .semibold)).foregroundStyle(OB.ink)
        }
        .accessibilityElement(children: .ignore)
        .obLabel("Hold \(state.companion.talk.words) to talk, in any app. Change it in Settings > Shortcuts.")
    }

    @ViewBuilder var replyControls: some View {
        OBSwitch(title: "Also speak replies", detail: "Off by default. Read on-screen answers aloud.",
                 isOn: $state.voiceOn, hint: "Turns spoken replies on or off. Answers stay written on screen either way.")
        if state.voiceOn {
            HStack(spacing: 12) {
                OBSegments(label: "Reply voice", options: [(SpeechSettings.Engine.system, "On this Mac"), (.openai, "OpenAI")],
                           selection: Binding(get: { state.replyEngine }, set: { e in
                               state.voiceEngine = e
                               state.voiceName = ""
                           }))
                .disabled(state.usesLocalLive)
                Button { state.playTestReply() } label: {
                    Label("Play a test reply", systemImage: "speaker.wave.2.fill").labelStyle(.titleAndIcon)
                }
                .buttonStyle(OBSecondaryButton())
                .obControl("Play a test reply", hint: "Speaks one sample line in the chosen voice. No microphone needed.")
            }
            Text(voiceNote).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }

    var voiceNote: String {
        if state.replyEngine == .system { return state.speechSettings.voice == nil
            ? "Default voice · " + NaturalVoices.defaultName + ". Spoken on this Mac."
            : "Spoken on this Mac. Change the voice in Settings → Voice." }
        return state.keyIsSaved("OPENAI_API_KEY")
            ? "Each reply's text goes to OpenAI." : "Needs an OpenAI key. Until then it speaks on this Mac."
    }

    // MARK: Speech to text

    @ViewBuilder var speechModelList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Speech to text").font(.system(.headline)).foregroundStyle(OB.ink)
                .obLabel("Speech to text").accessibilityAddTraits(.isHeader)
            if !speech.available {
                Text("Downloaded speech models need Python 3.12 or 3.13. You can set them up later in Settings → Voice.")
                    .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            } else if speech.needsRuntime {
                Text("Downloaded models need the speech runtime included in VoiceStation.dmg.")
                    .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                if state.usesLocalLive {
                    appleSpeechRow
                    Rectangle().fill(OB.line).frame(height: 1).padding(.leading, 14)
                }
                ForEach(Array(LocalSpeechModel.all.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { Rectangle().fill(OB.line).frame(height: 1).padding(.leading, 14) }
                    speechRow(m)
                }
                if !state.usesLocalLive {
                    Rectangle().fill(OB.line).frame(height: 1).padding(.leading, 14)
                    cloudRow
                }
            }
            .background(RoundedRectangle(cornerRadius: 14).fill(OB.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(OB.line, lineWidth: 1))
            Text(speechNote).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }

    var speechNote: String {
        if state.usesLocalLive {
            return "Local Live uses \(state.localSpeechLabel). Pause between requests. You can type while muted."
        }
        return state.speechModel.isEmpty
            ? "Nothing downloads until you pick a model. You can continue without one and pick it later in Settings > Voice."
            : "Your voice stays on this Mac, so Live mode stays off. The text of what you say still goes to your model."
    }

    func speechRow(_ m: LocalSpeechModel) -> some View {
        let s = speech.state(m.id)
        let inUse = state.speechModel == m.id && s == .ready
        return HStack(spacing: 12) {
            Image(systemName: inUse ? "checkmark.circle.fill" : "waveform")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(inUse ? OB.accentText : OB.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.name).font(.system(.body, weight: .semibold)).foregroundStyle(OB.ink)
                    Text(m.isDefault && !state.usesLocalLive ? "Recommended · \(m.size)" : m.size).font(.callout).foregroundStyle(OB.ink2)
                }
                if case .downloading(let p) = s {
                    HStack(spacing: 8) {
                        OBProgressBar(value: p).frame(width: 180)
                        Text("Downloading \(Int(p * 100))%").font(.callout.monospacedDigit()).foregroundStyle(OB.ink2)
                    }
                } else if case .failed(let why) = s {
                    Text(why).font(.callout).foregroundStyle(OB.ink).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(m.note).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            speechAction(m, s, inUse: inUse)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder func speechAction(_ m: LocalSpeechModel, _ s: SpeechModelState, inUse: Bool) -> some View {
        switch s {
        case .checking, .unavailable:
            if speech.available && !speech.needsRuntime && !isStatic { ProgressView().controlSize(.small) }
        case .missing, .failed:
            Button(s == .missing ? "Download" : "Try again") { download(m) }
                .buttonStyle(OBSecondaryButton())
                .disabled(speech.working != nil || speech.needsRuntime || !speech.available)
                .obControl("Download \(m.name)", hint: "Downloads \(m.size) once from Hugging Face, checks every file, then keeps your voice on this Mac")
        case .downloading:
            Button("Cancel") { speech.cancel() }
                .buttonStyle(OBSecondaryButton())
                .obControl("Cancel download", hint: "Stops the \(m.name) download. Nothing half-downloaded is kept.")
        case .ready:
            if inUse {
                OBStatusTag(on: true, onText: "In use").obLabel("\(m.name): in use")
            } else {
                Button("Use") { state.speechModel = m.id }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("Use \(m.name)", hint: "Already on this Mac. Turns your speech into text here.")
            }
        }
    }

    func download(_ m: LocalSpeechModel) {
        speech.install(m.id) { [state] in state.speechModel = m.id }
    }

    var appleSpeechRow: some View {
        let on = state.selectedLiveProvider == LocalLive.device.rawValue
        return HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : "waveform")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(on ? OB.accentText : OB.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Apple on-device speech").font(.system(.body, weight: .semibold)).foregroundStyle(OB.ink)
                Text("Built into macOS. Live captions need a supported language and Speech Recognition permission.")
                    .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if on {
                OBStatusTag(on: true, onText: "Selected").obLabel("Apple on-device speech selected")
            } else {
                Button("Use") { state.useAppleSpeech() }.buttonStyle(OBSecondaryButton())
                    .obControl("Use Apple on-device speech", hint: "Switches to built-in speech recognition on this Mac.")
                    .disabled(speech.working != nil)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    var cloudRow: some View {
        let on = state.speechModel.isEmpty
        return HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : "cloud")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(on ? OB.accentText : OB.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Cloud").font(.system(.body, weight: .semibold)).foregroundStyle(OB.ink)
                Text("No download. Your voice goes with your request, to the companies you agreed to.")
                    .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if on {
                OBStatusTag(on: true, onText: "In use").obLabel("Cloud speech to text: in use")
            } else {
                Button("Use") { state.speechModel = "" }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("Use cloud speech to text", hint: "Sends your voice with your request instead of keeping it on this Mac")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// A thin progress bar drawn in SwiftUI (so it also renders to PNG).
struct OBProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(OB.line)
                Capsule().fill(OB.action).frame(width: g.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Download progress")
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}
