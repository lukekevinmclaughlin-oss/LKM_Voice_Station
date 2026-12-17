import VoiceStationClient
import VoiceStationCore
import SwiftUI

/// The one plain screen shown once before any frame is sent: what Voice Station
/// sends, and to whom, with a way to switch to Private mode.
struct ShareConsent: View {
    @ObservedObject var state: AppState
    var accepted: () -> Void
    @ViewState var apps: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(state.disclosureText)
                .font(T.body).foregroundStyle(P.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.vertical, 12).padding(.leading, 14).padding(.trailing, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.surfaceSubtle))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.hairline, lineWidth: 1))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5).fill(P.action).frame(width: 3).padding(.vertical, 10)
                }
            if let new = state.disclosureNewLine {
                Text(new).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.ink)
            }
            if state.captureMode == .app {
                HStack(spacing: 8) {
                    Text("App to share").font(T.callout).foregroundStyle(P.ink2)
                    Picker("", selection: $state.privateApp) {
                        Text("Pick an app").tag("")
                        ForEach(apps, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 200)
                    .accessibilityLabel("App to share in Private mode")
                }
                Text(state.sendingText).font(T.callout).foregroundStyle(P.ink3)
            } else {
                Text(Disclosure.privateModeHint).font(T.callout).foregroundStyle(P.ink3)
            }
            HStack(spacing: 10) {
                Button("I understand") {
                    state.acceptDisclosure()
                    accepted()
                }
                .buttonStyle(PrimaryButton())
                .disabled(state.captureMode == .app && state.sharedApp == nil)
                Button(state.captureMode == .screen ? "Use Private mode instead" : "Share the whole screen") {
                    state.captureMode = state.captureMode == .screen ? .app : .screen
                }
                .buttonStyle(SecondaryButton())
            }
            .padding(.top, 2)
        }
        .onAppear { apps = SettingsView.appChoices(state.privateApp) }
    }
}

/// Standalone window for installs that finished onboarding before the
/// disclosure existed, or skipped it: shown before the first connection.
struct DisclosureView: View {
    @ObservedObject var state: AppState
    var done: () -> Void = {}

    var body: some View {
        let _ = state.accent
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                DropMark(size: 24)
                Text("Before Voice Station starts").font(T.title).foregroundStyle(P.ink)
            }
            .padding(.bottom, 16)
            ShareConsent(state: state, accepted: done)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: 500, height: 290, alignment: .topLeading)
        .background(P.surface)
    }
}
