import AppKit
import SwiftUI

/// Voice Station design tokens, aligned with AI Station Alpha's design system:
/// crisp white surfaces & near-black ink in Light mode, true matte Manta Black
/// (#060606 / #0B0B0B / #111111) with zero blue cast in Dark mode, one cobalt
/// accent (#174BFF / #7F9BFF), flat panels with 1 px hairlines, and status
/// colours rendered with labels and borders rather than pastel washes.
public enum Theme {
    /// App theme preference matching AI Station Alpha (`Manta Black`, `Light`, `System`).
    public enum Appearance: String, CaseIterable, Identifiable, Sendable {
        case dark = "dark"
        case light = "light"
        case system = "system"

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .dark: return "Manta Black"
            case .light: return "Light"
            case .system: return "System"
            }
        }
        public var nsAppearance: NSAppearance? {
            switch self {
            case .dark: return NSAppearance(named: .darkAqua)
            case .light: return NSAppearance(named: .aqua)
            case .system: return nil
            }
        }
    }

    /// Accessible accent palette matching AI Station Alpha (`src/shared/accent.ts`).
    /// Every light/dark shade meets WCAG AA (>= 4.5:1) against both canvas and muted row fills.
    public enum Accent: String, CaseIterable, Identifiable, Sendable {
        case blue, violet, teal, green, orange, rose, graphite

        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }

        public var lightHex: UInt32 {
            switch self {
            case .blue: return 0x174BFF
            case .violet: return 0x6331D4
            case .teal: return 0x096E69
            case .green: return 0x136D32
            case .orange: return 0xAD390B
            case .rose: return 0xBB2156
            case .graphite: return 0x475467
            }
        }

        public var lightHoverHex: UInt32 {
            switch self {
            case .blue: return 0x1238BF
            case .violet: return 0x4E23B0
            case .teal: return 0x065753
            case .green: return 0x0E5526
            case .orange: return 0x872B08
            case .rose: return 0x921842
            case .graphite: return 0x344054
            }
        }

        public var darkHex: UInt32 {
            switch self {
            case .blue: return 0x7F9BFF
            case .violet: return 0xB49AFF
            case .teal: return 0x53CEBF
            case .green: return 0x70CE8D
            case .orange: return 0xFF9E67
            case .rose: return 0xFF8DB1
            case .graphite: return 0xC7CDD7
            }
        }

        public var darkHoverHex: UInt32 {
            switch self {
            case .blue: return 0xA3B8FF
            case .violet: return 0xCAB7FF
            case .teal: return 0x7ADBD0
            case .green: return 0x90DAA7
            case .orange: return 0xFFB68C
            case .rose: return 0xFFA9C4
            case .graphite: return 0xDEE2E8
            }
        }

        public var swatch: Color {
            Theme.dynamic(lightHex, darkHex)
        }
    }

    nonisolated(unsafe) public static var accent: Accent = .blue

    /// Light/dark colour from two hex values (alpha optional).
    static func dynamic(_ light: UInt32, _ dark: UInt32, la: CGFloat = 1, da: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let isDark = app.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            return isDark ? NSColor(hex: dark, alpha: da) : NSColor(hex: light, alpha: la)
        })
    }

    /// Dynamic accent colour that tracks `Theme.accent` in both Light and Manta Black.
    static func dynamicAccent(hover: Bool = false, la: CGFloat = 1, da: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let isDark = app.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            let a = Theme.accent
            let hex = isDark ? (hover ? a.darkHoverHex : a.darkHex) : (hover ? a.lightHoverHex : a.lightHex)
            return NSColor(hex: hex, alpha: isDark ? da : la)
        })
    }

    public enum Palette {
        // Brand & Action Accent (AI Station Alpha cobalt default)
        public static let brandCobalt = Color(nsColor: NSColor(hex: 0x174BFF))
        public static let action = dynamicAccent()
        public static let actionHover = dynamicAccent(hover: true)
        public static let actionSoft = dynamicAccent(la: 0.11, da: 0.16)
        public static let onAccent = dynamic(0xFFFFFF, 0x090909)

        // Backwards-compatible aliases mapped to the active accent
        public static let canopy = action
        public static let canopyHi = actionHover
        public static let canopyDeep = actionHover
        public static let canopySoft = actionSoft
        public static let sky = action

        // Status colours (label + border, never pastel wash)
        public static let success = dynamic(0x006E63, 0x3CC2B4)
        public static let warning = dynamic(0x984600, 0xF0A35E)
        public static let warningDeep = dynamic(0x7A3700, 0xD98B44)
        public static let danger = dynamic(0xB42318, 0xF97066)
        public static let slate = dynamic(0x475467, 0x98A2B3)

        // Backwards-compatible status aliases
        public static let landed = success
        public static let hold = warning
        public static let holdDeep = warningDeep
        public static let cutaway = danger

        // Ink scale
        public static let ink = dynamic(0x101828, 0xF7F7F7)
        public static let ink2 = dynamic(0x344054, 0xDEDEDE)
        public static let ink3 = dynamic(0x475467, 0xB4B4B4)

        // Hairlines & control edges
        public static let hairline = dynamic(0xE4E7EC, 0x292929)
        public static let hairlineStrong = dynamic(0xD0D5DD, 0x383838)
        public static let controlBorder = dynamic(0x667085, 0x909090)

        // Surfaces: IndexHalo crisp white (light) / Manta Black matte layers (dark)
        public static let surface = dynamic(0xFFFFFF, 0x0B0B0B)
        public static let surfaceSubtle = dynamic(0xF7F8FA, 0x111111)
        public static let surfaceMuted = dynamic(0xF2F4F7, 0x181818)
        public static let surfaceChrome = dynamic(0xF7F8FA, 0x060606)
        public static let surfaceRaised = dynamic(0xFFFFFF, 0x161616)
        public static let surfaceFloating = dynamic(0xFFFFFF, 0x1A1A1A)
        public static let surfaceActive = dynamic(0xFFFFFF, 0x242424)
        public static let surfaceSunken = surfaceSubtle
        public static let materialTint = dynamic(0xFFFFFF, 0x1A1A1A, la: 0.88, da: 0.92)
        public static let topCatch = dynamic(0xFFFFFF, 0xFFFFFF, la: 0.0, da: 0.06)
        public static let stratos = Color(nsColor: NSColor(hex: 0x060606))
    }

    public enum Gradient {
        public static func color(for s: BuddyState) -> Color {
            switch s {
            case .waiting, .paused: return Palette.warning
            case .error: return Palette.danger
            case .done: return Palette.success
            default: return Palette.action
            }
        }

        public static func colors(for s: BuddyState) -> [Color] {
            let c = color(for: s)
            return [c, c]
        }

        public static func body(for s: BuddyState) -> LinearGradient {
            LinearGradient(colors: colors(for: s), startPoint: .topLeading, endPoint: .bottomTrailing)
        }

        /// Calm architectural neutral tray backdrop for demos and stage previews.
        public static let altitude = LinearGradient(
            colors: [Palette.surfaceChrome, Palette.surfaceSubtle],
            startPoint: .top, endPoint: .bottom)
    }

    public enum Typography {
        public static let display = Font.system(size: 24, weight: .semibold)
        public static let title = Font.system(size: 16, weight: .semibold)
        public static let headline = Font.system(size: 13.5, weight: .semibold)
        public static let body = Font.system(size: 13)
        public static let bubble = Font.system(size: 13, weight: .medium)
        public static let label = Font.system(size: 12, weight: .medium)
        public static let callout = Font.system(size: 12)
        public static let caption = Font.system(size: 11.5, weight: .medium)
        public static let mono = Font.system(size: 11.5, design: .monospaced)
        public static let monoStrong = Font.system(size: 11.5, weight: .semibold, design: .monospaced)
    }

    public enum Radius {
        public static let bubble: CGFloat = 12, popover: CGFloat = 14, window: CGFloat = 14, card: CGFloat = 12
        public static let field: CGFloat = 8, button: CGFloat = 8, segment: CGFloat = 6, keycap: CGFloat = 5
        public static let tray: CGFloat = 18
    }

    public enum Space {
        public static let s4: CGFloat = 4, s6: CGFloat = 6, s8: CGFloat = 8, s12: CGFloat = 12
        public static let s16: CGFloat = 16, s20: CGFloat = 20, s24: CGFloat = 24, s32: CGFloat = 32
        public static let popoverPadding: CGFloat = 14
    }

    public enum Motion {
        public static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        static func ease(_ d: Double) -> Animation {
            reduce ? .easeOut(duration: 0.12) : .timingCurve(0.22, 1, 0.36, 1, duration: d)
        }
        static func spring(_ r: Double, _ d: Double) -> Animation {
            reduce ? .easeOut(duration: 0.14) : .spring(response: r, dampingFraction: d)
        }
        public static var snappy: Animation { ease(0.16) }
        public static var buddy: Animation { spring(0.38, 0.78) }
        public static var soft: Animation { ease(0.20) }
        public static var pop: Animation { ease(0.16) }
    }

    public enum Duration {
        public static let micro = 0.12, fast = 0.16, base = 0.20, slow = 0.24
    }

    public enum Buddy {
        public static let size: CGFloat = 28
        public static let ringDiameter: CGFloat = 20.2
        static let ringWidth: CGFloat = 2.25
        static let keylineWidth: CGFloat = 4.65
        static let dotDiameter: CGFloat = 4.6
        static let dotOutline: CGFloat = 7
        public static let tip = CGPoint(x: size / 2, y: size / 2)
        public static let tipToCenter = CGSize.zero
        public static let restOffset = CGSize(width: 24, height: 20)
        public static let breathPeriod: Double = 3.6
        public static func flightDuration(_ d: CGFloat) -> Double { min(max(Double(d) / 900, 0.55), 1.2) / speed.factor }

        /// How fast the companion glides to a target (Settings > General).
        public enum Speed: String, CaseIterable, Sendable {
            case slow, normal, fast
            public var factor: Double { self == .slow ? 0.65 : self == .fast ? 1.6 : 1 }
        }
        nonisolated(unsafe) public static var speed: Speed = .normal
        public static func arcLift(_ d: CGFloat) -> CGFloat { min(d * 0.22, 110) }
        public static let trailSamples = 12
        public static let trailStep: Double = 0.022
        public static let maxTilt: Double = 40
        public static let pillGap: CGFloat = 22
    }

    public enum Accessibility {
        public static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
        public static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    }
}

/// What the cursor shows. One mapping from protocol labels, in one place.
public enum BuddyState: String, CaseIterable, Sendable {
    case idle, listening, thinking, working, waiting, paused, error, done

    public init(label: String) {
        switch label {
        case "Listening": self = .listening
        case "Thinking": self = .thinking
        case "Working": self = .working
        case "Paused": self = .paused
        case "Waiting for you": self = .waiting
        default: self = .idle
        }
    }

    public var word: String {
        switch self {
        case .idle: return ""
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .working: return "Working"
        case .waiting: return "Waiting for you"
        case .paused: return "Paused"
        case .error: return "Error"
        case .done: return "Done"
        }
    }

    public var dot: Color {
        switch self {
        case .waiting, .paused: return Theme.Palette.warning
        case .error: return Theme.Palette.danger
        case .done: return Theme.Palette.success
        default: return Theme.Palette.action
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// Matte frosted surface matching AI Station Alpha floating menus and popovers:
/// 88%–92% opaque surface over subtle blur, crisp 1 px border, and subtle top light catch in dark mode.
public struct FloatingSurface<S: Shape>: ViewModifier {
    let shape: S
    let material: Material
    let borderColor: Color?

    public init(shape: S, material: Material, borderColor: Color? = nil) {
        self.shape = shape
        self.material = material
        self.borderColor = borderColor
    }

    public func body(content: Content) -> some View {
        let solid = Theme.Accessibility.reduceTransparency || Theme.Accessibility.increaseContrast
            || ProcessInfo.processInfo.environment["VOICE_STATION_SOLID"] == "1"
        let strokeColor = borderColor
            ?? (Theme.Accessibility.increaseContrast ? Theme.Palette.ink.opacity(0.45) : Theme.Palette.hairlineStrong)
        content
            .background {
                if solid {
                    shape.fill(Theme.Palette.surfaceFloating)
                } else {
                    shape.fill(material).overlay(shape.fill(Theme.Palette.materialTint))
                }
            }
            .overlay(shape.stroke(Theme.Palette.topCatch, lineWidth: 1).padding(0.5))
            .overlay(shape.stroke(strokeColor, lineWidth: Theme.Accessibility.increaseContrast ? 1.5 : 1))
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
    }
}

extension View {
    public func floatingSurface<S: Shape>(_ shape: S, material: Material = .ultraThinMaterial, borderColor: Color? = nil) -> some View {
        modifier(FloatingSurface(shape: shape, material: material, borderColor: borderColor))
    }
}
