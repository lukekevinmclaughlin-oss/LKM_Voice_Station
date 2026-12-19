import VoiceStationClient
import VoiceStationCore
import SwiftUI

typealias P = Theme.Palette
typealias T = Theme.Typography

/// Voice Station brand mark: white directional Drop with cobalt voice bars on a
/// solid `#174BFF` rounded tile, matching AI Station Alpha's `BrandMark` in both
/// Light and Manta Black modes.
struct DropMark: View {
    var size: CGFloat = 18
    var body: some View {
        let radius = size * 0.22
        let inset = size * 0.16
        let inner = size - inset * 2
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(P.brandCobalt)
            ZStack {
                DropShape().fill(Color.white)
                HStack(spacing: max(1, inner * 0.085)) {
                    Capsule().frame(width: max(1.1, inner * 0.075), height: inner * 0.18)
                    Capsule().frame(width: max(1.1, inner * 0.075), height: inner * 0.30)
                    Capsule().frame(width: max(1.1, inner * 0.075), height: inner * 0.18)
                }
                .foregroundStyle(P.brandCobalt)
                .position(x: inner * (16.0 / 28.0), y: inner * (16.0 / 28.0))
            }
            .frame(width: inner, height: inner)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// One preference for the setup window, task controls, bar and native menus.
struct CursorFollowToggle: View {
    static let title = "Follow my cursor"
    static let hint = "When off, Halo rests near the bottom right of the main display between tasks."
    @Binding var isOn: Bool
    @Environment(\.onboardingStatic) private var isStatic

    var body: some View {
        let control = Toggle(Self.title, isOn: $isOn)
        Group {
            if isStatic {
                // The onboarding image renderer cannot draw AppKit switches.
                control.toggleStyle(CanopySwitch())
            } else {
                control.toggleStyle(.switch).controlSize(.small)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .tint(P.action)
        .fixedSize()
        .help(Self.hint)
        .accessibilityHint(Self.hint)
    }
}

/// Bordered status tag matching AI Station Alpha's `.tag`:
/// label + 1 px status border on clean surface, never a pastel wash.
struct StatusTag: View {
    enum Tone { case neutral, good, warn, bad, accent }
    let text: String
    var tone: Tone = .neutral
    var showDot: Bool = false
    var pulsing: Bool = false

    var color: Color {
        switch tone {
        case .neutral: return P.ink2
        case .good: return P.success
        case .warn: return P.warning
        case .bad: return P.danger
        case .accent: return P.action
        }
    }

    var borderColor: Color {
        switch tone {
        case .neutral: return P.hairlineStrong
        default: return color
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            if showDot {
                Circle().fill(tone == .neutral ? P.ink3 : color).frame(width: 6, height: 6)
                    .opacity(pulsing ? 0.75 : 1)
            }
            Text(text).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .frame(height: 21)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(P.surface))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(borderColor, lineWidth: 1))
    }
}

struct Keycap: View {
    let text: String
    var lit = false
    var body: some View {
        Text(text)
            .font(T.mono)
            .foregroundStyle(P.ink2)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.keycap, style: .continuous).fill(P.surface))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.keycap, style: .continuous)
                .stroke(lit ? P.action : P.hairlineStrong, lineWidth: lit ? 1.5 : 1))
    }
}

/// Dry-run | Background | Drive | Guide, matching AI Station Alpha's `.segmented`.
struct ModeSegments: View {
    @Binding var mode: InputMode
    var driveAllowed: Bool
    var body: some View {
        HStack(spacing: 2) {
            ForEach(InputMode.allCases, id: \.self) { m in
                let disabled = m == .drive && !driveAllowed
                let active = mode == m
                Button { if !disabled { mode = m } } label: {
                    Text(m.title)
                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                        .foregroundStyle(disabled ? P.ink3.opacity(0.55) : (active ? P.ink : P.ink2))
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous)
                                    .fill(P.surfaceActive)
                                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous)
                                        .stroke(P.hairlineStrong.opacity(0.75), lineWidth: 0.75))
                                    .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(disabled ? "Turn on Allow Drive mode in Settings first" : m.note)
                .accessibilityLabel(m.title)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).fill(P.surfaceMuted))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).stroke(P.hairline, lineWidth: 1))
        .animation(Theme.Motion.snappy, value: mode)
    }
}

/// Generic compact segmented control matching AI Station Alpha's `.segmented`.
struct StationSegmented<V: Hashable>: View {
    let options: [(value: V, title: String)]
    @Binding var selection: V

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let opt = options[i]
                let active = selection == opt.value
                Button { selection = opt.value } label: {
                    Text(opt.title)
                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? P.ink : P.ink2)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous)
                                    .fill(P.surfaceActive)
                                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous)
                                        .stroke(P.hairlineStrong.opacity(0.75), lineWidth: 0.75))
                                    .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).fill(P.surfaceMuted))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).stroke(P.hairline, lineWidth: 1))
        .animation(Theme.Motion.snappy, value: selection)
    }
}

extension InputMode {
    var title: String {
        switch self {
        case .dryRun: return "Dry-run"
        case .background: return "Background"
        case .drive: return "Drive"
        case .guide: return "Guide"
        }
    }
    var note: String {
        switch self {
        case .dryRun: return "Shows what it would do. Nothing is clicked."
        case .background: return "Acts in your apps while you keep working. Your pointer stays put."
        case .drive: return "Uses your real mouse and keyboard. Move to take over."
        case .guide: return "Explains, points and draws. You do the clicking; it never acts."
        }
    }
}

/// 16 pt bordered status glyph (label/line, never pastel wash).
struct StepGlyph: View {
    let status: Step.Status
    var time: Double = 0
    var body: some View {
        ZStack {
            switch status {
            case .done:
                Circle().fill(P.surface)
                Circle().stroke(P.success, lineWidth: 1)
                Image(systemName: "checkmark").font(.system(size: 7.5, weight: .bold)).foregroundStyle(P.success)
            case .active:
                Circle().fill(P.surface)
                Circle().stroke(P.action, lineWidth: 1.2)
                Circle().fill(P.action).frame(width: 5.5, height: 5.5)
                    .opacity(Theme.Motion.reduce ? 1 : 0.45 + 0.55 * cos(time * 4))
            case .waiting:
                Circle().fill(P.surface)
                Circle().stroke(P.warning, lineWidth: 1.8).padding(1.5)
            case .todo:
                Circle().stroke(P.hairlineStrong, lineWidth: 1).padding(1.5)
            case .failed:
                Circle().fill(P.surface)
                Circle().stroke(P.danger, lineWidth: 1)
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold)).foregroundStyle(P.danger)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

struct SectionHeader: View {
    let text: String
    var trailing: AnyView? = nil
    var body: some View {
        HStack {
            Text(text).font(T.caption).foregroundStyle(P.ink3)
            Spacer()
            trailing
        }
    }
}

/// Flat primary button matching AI Station Alpha `.btn[data-variant='primary']`
/// (solid cobalt fill, crisp `onAccent` text, 8 px radius, zero drop shadow or gradient).
struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(isEnabled ? P.onAccent : P.ink3)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .fill(isEnabled ? (configuration.isPressed ? P.actionHover : P.action) : P.surfaceMuted))
            .overlay {
                if !isEnabled {
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .stroke(P.hairline, lineWidth: 1)
                }
            }
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

/// Flat bordered secondary button matching AI Station Alpha `.btn`.
struct SecondaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(isEnabled ? P.ink : P.ink3)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .fill(configuration.isPressed ? P.surfaceMuted : (isEnabled ? P.surface : P.surfaceSubtle)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .stroke(isEnabled ? P.hairlineStrong : P.hairline, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

/// Quiet text/ghost action button.
struct LinkButton: ButtonStyle {
    var color: Color = P.ink2
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(color)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Compact cobalt switch matching AI Station Alpha `.switch` (32 x 18 capsule).
struct CanopySwitch: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 12)
            Button { if isEnabled { configuration.isOn.toggle() } } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? P.action : P.hairlineStrong)
                        .frame(width: 32, height: 18)
                    Circle()
                        .fill(configuration.isOn ? P.onAccent : Color.white)
                        .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                        .frame(width: 14, height: 14)
                        .padding(2)
                }
                .opacity(isEnabled ? 1 : 0.45)
                .animation(Theme.Motion.snappy, value: configuration.isOn)
            }
            .buttonStyle(.plain)
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

/// Grouped flat card container matching AI Station Alpha `.settings-group-card`.
struct StationGroupCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(P.ink)
                .padding(.leading, 2)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.surfaceSubtle))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.hairline, lineWidth: 1))
        }
    }
}

/// Standard settings row with hairline separator matching AI Station Alpha `.field`.
struct StationFieldRow<Control: View>: View {
    let label: String
    var help: String? = nil
    var divider: Bool = true
    @ViewBuilder let control: () -> Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(P.ink)
                    if let help {
                        Text(help)
                            .font(T.callout)
                            .foregroundStyle(P.ink3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                control()
            }
            .padding(.vertical, 12)
            if divider { Divider().overlay(P.hairline) }
        }
    }
}

struct FormHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(P.ink) }
}

func formatDuration(_ s: Double) -> String {
    if s < 10 { return String(format: "%.1f s", s) }
    if s < 60 { return String(format: "%.0f s", s) }
    if s < 3600 { return String(format: "%.0f min", s / 60) }
    return String(format: "%.0f h", s / 3600)
}
