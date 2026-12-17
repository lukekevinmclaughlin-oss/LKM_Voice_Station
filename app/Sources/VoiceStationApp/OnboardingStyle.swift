import AppKit
import VoiceStationClient
import SwiftUI

/// Onboarding look aligned with AI Station Alpha's design system:
/// crisp white surfaces & near-black ink in Light, matte Manta Black in Dark,
/// one cobalt accent, flat panels with 1 px hairlines, and every text pair
/// passing WCAG 2.1 AA (>= 4.5:1) in both light and dark.
enum OB {
    struct Pair: Equatable { let light: UInt32, dark: UInt32 }

    // Text and surfaces (exact AI Station Alpha tokens)
    static let inkHex = Pair(light: 0x101828, dark: 0xF7F7F7)
    static let ink2Hex = Pair(light: 0x475467, dark: 0xB4B4B4)
    static let surfaceHex = Pair(light: 0xFFFFFF, dark: 0x0B0B0B)
    static let chromeHex = Pair(light: 0xF7F8FA, dark: 0x060606)
    static let cardHex = Pair(light: 0xF7F8FA, dark: 0x111111)
    static let cardOnHex = Pair(light: 0xFFFFFF, dark: 0x181818)
    static let mutedHex = Pair(light: 0xF2F4F7, dark: 0x181818)
    /// Cobalt action accent: white ink in Light, near-black ink in Manta Black (both >= 5.3:1).
    static let actionHex = Pair(light: 0x174BFF, dark: 0x7F9BFF)
    static let actionTextHex = Pair(light: 0xFFFFFF, dark: 0x090909)
    /// Accent text (links, "Selected"): passes AA on surface, card, and selected card.
    static let accentTextHex = Pair(light: 0x174BFF, dark: 0x7F9BFF)
    /// Granted / success teal.
    static let okHex = Pair(light: 0x006E63, dark: 0x3CC2B4)
    static let lineHex = Pair(light: 0xE4E7EC, dark: 0x292929)
    static let lineStrongHex = Pair(light: 0xD0D5DD, dark: 0x383838)
    /// Hero text on the stage tray.
    static let heroInkHex = Pair(light: 0x101828, dark: 0xF7F7F7)

    static func color(_ p: Pair) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let dark = app.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            return NSColor(hex: dark ? p.dark : p.light)
        })
    }

    static let ink = color(inkHex)
    static let ink2 = color(ink2Hex)
    static let surface = color(surfaceHex)
    static let chrome = color(chromeHex)
    static let card = color(cardHex)
    static let cardOn = color(cardOnHex)
    static let muted = color(mutedHex)
    static let action = color(actionHex)
    static let actionText = color(actionTextHex)
    static let accentText = color(accentTextHex)
    static let ok = color(okHex)
    static let line = color(lineHex)
    static let lineStrong = color(lineStrongHex)
    static let heroInk = color(heroInkHex)

    /// Text drawn on a background; the contrast test walks this list.
    static let textPairs: [(name: String, text: Pair, on: Pair)] = [
        ("ink on surface", inkHex, surfaceHex), ("ink2 on surface", ink2Hex, surfaceHex),
        ("ink on card", inkHex, cardHex), ("ink2 on card", ink2Hex, cardHex),
        ("ink on selected card", inkHex, cardOnHex), ("ink2 on selected card", ink2Hex, cardOnHex),
        ("accent on surface", accentTextHex, surfaceHex), ("accent on card", accentTextHex, cardHex),
        ("accent on selected card", accentTextHex, cardOnHex),
        ("ok on card", okHex, cardHex), ("ok on surface", okHex, surfaceHex),
        ("button text", actionTextHex, actionHex),
    ]

    /// Calm architectural stage tray stops (subtle neutral in Light, Manta Black in Dark).
    static let skyLight: [UInt32] = [0xF7F8FA, 0xF2F4F7]
    static let skyDark: [UInt32] = [0x111111, 0x060606]

    static func sky(_ scheme: ColorScheme) -> LinearGradient {
        LinearGradient(colors: (scheme == .dark ? skyDark : skyLight).map { Color(nsColor: NSColor(hex: $0)) },
                       startPoint: .top, endPoint: .bottom)
    }

    // MARK: - WCAG

    static func luminance(_ hex: UInt32) -> Double {
        func ch(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * ch((hex >> 16) & 0xFF) + 0.7152 * ch((hex >> 8) & 0xFF) + 0.0722 * ch(hex & 0xFF)
    }

    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

// MARK: - VoiceOver

/// What the onboarding views gave VoiceOver while rendering. Tests turn it on,
/// render each screen and check that every control has a label and a hint.
@MainActor
enum OBAccessibilityLog {
    struct Entry: Equatable { let label: String; let hint: String?; let control: Bool }
    static var recording = false
    static var entries: [Entry] = []
}

extension View {
    /// A control: label and hint for VoiceOver (and the onboarding accessibility test).
    @MainActor
    func obControl(_ label: String, hint: String, value: String? = nil) -> some View {
        if OBAccessibilityLog.recording { OBAccessibilityLog.entries.append(.init(label: label, hint: hint, control: true)) }
        return accessibilityLabel(label).accessibilityHint(hint).accessibilityValue(value ?? "")
    }

    /// Something VoiceOver reads that is not a control (a heading, a status).
    @MainActor
    func obLabel(_ label: String) -> some View {
        if OBAccessibilityLog.recording { OBAccessibilityLog.entries.append(.init(label: label, hint: nil, control: false)) }
        return accessibilityLabel(label)
    }
}

// MARK: - Buttons

struct OBPrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: .semibold))
            .foregroundStyle(OB.actionText)
            .padding(.horizontal, 18)
            .frame(minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(OB.action))
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct OBSecondaryButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: .medium))
            .foregroundStyle(OB.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(configuration.isPressed ? OB.muted : OB.surface))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(OB.lineStrong, lineWidth: 1))
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Quiet text button (Back, Skip, links).
struct OBTextButton: ButtonStyle {
    var accent = false
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: .medium))
            .foregroundStyle(accent ? OB.accentText : OB.ink2)
            .padding(.vertical, 6).padding(.horizontal, 4)
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

/// A selectable card styled like AI Station Alpha `.choice-card`:
/// 12 px radius, 1 px hairline border, 2 px cobalt ring and bordered "Selected" tag when chosen.
struct OBChoiceCard: View {
    let icon: String
    let title: String
    let line: String
    var footnote: String?
    let selected: Bool
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(selected ? OB.actionText : OB.ink2)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? OB.action : OB.surface))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(selected ? Color.clear : OB.line, lineWidth: 1))
                        .accessibilityHidden(true)
                    Text(title).font(.system(.title3, weight: .semibold)).foregroundStyle(OB.ink)
                    Spacer(minLength: 4)
                    if selected {
                        Label("Selected", systemImage: "checkmark.circle.fill")
                            .font(.system(.callout, weight: .semibold)).foregroundStyle(OB.accentText)
                            .labelStyle(.titleAndIcon)
                    }
                }
                Text(line).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
                if let footnote {
                    Text(footnote).font(.system(.callout, weight: .semibold)).foregroundStyle(OB.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? OB.cardOn : OB.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(selected ? OB.action : OB.line, lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(enabled ? 1 : 0.6)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .obControl(title, hint: [line, footnote].compactMap { $0 }.joined(separator: ". "),
                   value: selected ? "Selected" : "Not selected")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A segmented choice styled like AI Station Alpha `.segmented` (pure SwiftUI so it renders to PNG).
struct OBSegments<V: Hashable>: View {
    let label: String
    let options: [(value: V, title: String)]
    @Binding var selection: V
    var enabled = true

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let o = options[i]
                let on = o.value == selection
                Button { selection = o.value } label: {
                    HStack(spacing: 5) {
                        if on { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).accessibilityHidden(true) }
                        Text(o.title).font(.system(.callout, weight: on ? .semibold : .medium))
                    }
                    .foregroundStyle(on ? OB.ink : OB.ink2)
                    .padding(.horizontal, 11).frame(minHeight: 28)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? OB.surface : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(on ? OB.lineStrong : Color.clear, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .obControl("\(label): \(o.title)", hint: "Choose \(o.title) for \(label.lowercased())",
                           value: on ? "Selected" : "Not selected")
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(OB.muted))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(OB.line, lineWidth: 1))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }
}

/// On/off switch with the word next to it, never colour alone.
struct OBSwitch: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool
    var hint: String

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(.body, weight: .semibold)).foregroundStyle(OB.ink)
                    if let detail {
                        Text(detail).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Text(isOn ? "On" : "Off").font(.system(.callout, weight: .medium)).foregroundStyle(OB.ink2)
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(isOn ? OB.action : OB.lineStrong).frame(width: 34, height: 20)
                    Circle().fill(isOn ? OB.actionText : Color.white).frame(width: 16, height: 16).padding(2)
                        .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .obControl(title, hint: hint, value: isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

/// Bordered status tag matching AI Station Alpha `.tag` (never a pastel wash).
struct OBStatusTag: View {
    let on: Bool
    var onText = "On"
    var offText = "Off"
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 12, weight: .semibold))
            Text(on ? onText : offText).font(.system(.callout, weight: .medium))
        }
        .foregroundStyle(on ? OB.ok : OB.ink2)
        .padding(.horizontal, 9).frame(minHeight: 24)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(OB.surface))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(on ? OB.ok : OB.lineStrong, lineWidth: 1))
    }
}

struct OBKeycap: View {
    let text: String
    var small = false
    var body: some View {
        Text(text).font(.system(small ? .callout : .body, design: .monospaced).weight(.semibold)).foregroundStyle(OB.ink)
            .padding(.horizontal, small ? 7 : 10).frame(minWidth: small ? 30 : 40, minHeight: small ? 24 : 32)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(OB.surface))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(OB.lineStrong, lineWidth: 1))
    }
}
