import AppKit
import SwiftUI

/// The same open ring and fixed centre are used by the desktop pointer,
/// the menu bar, window headers and drawn annotations.
public struct HaloMark: View {
    public let size: CGFloat
    public init(size: CGFloat = 18) { self.size = size }

    public var body: some View {
        Canvas { context, bounds in
            context.withCGContext { Self.draw(in: $0, rect: CGRect(origin: .zero, size: bounds)) }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.20), radius: size / 22, y: size / 36)
        .accessibilityHidden(true)
    }

    /// The square includes room for the white outline on dark surfaces.
    public static func draw(in context: CGContext, rect: CGRect, template: Bool = false) {
        let scale = min(rect.width, rect.height) / Theme.Buddy.size
        guard scale > 0 else { return }
        func circle(_ diameter: CGFloat) -> CGRect {
            let d = diameter * scale
            return CGRect(x: rect.midX - d / 2, y: rect.midY - d / 2, width: d, height: d)
        }
        let ring = circle(Theme.Buddy.ringDiameter)
        context.saveGState()
        defer { context.restoreGState() }
        func layer(_ color: NSColor, stroke: CGFloat, dot: CGFloat) {
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(stroke * scale)
            context.strokeEllipse(in: ring)
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: circle(dot))
        }
        // macOS uses only alpha for idle menu templates, so a white
        // keyline would thicken the ring and close the gap around the dot.
        if !template {
            layer(.white, stroke: Theme.Buddy.keylineWidth, dot: Theme.Buddy.dotOutline)
        }
        layer(template ? .black : NSColor(hex: 0x174BFF),
              stroke: Theme.Buddy.ringWidth, dot: Theme.Buddy.dotDiameter)
    }
}

/// Status stays outside the centre so it never replaces the target dot.
struct BuddyGlyph: View {
    let state: BuddyState
    var body: some View {
        Group {
            switch state {
            case .paused, .waiting:
                HStack(spacing: 2.2) {
                    RoundedRectangle(cornerRadius: 0.8).frame(width: 2.2, height: 7)
                    RoundedRectangle(cornerRadius: 0.8).frame(width: 2.2, height: 7)
                }
            case .error:
                Text("!").font(.system(size: 10, weight: .heavy))
            case .done:
                Image(systemName: "checkmark").font(.system(size: 7.5, weight: .heavy))
            case .listening:
                HStack(spacing: 1.8) {
                    Capsule().frame(width: 1.6, height: 4.5)
                    Capsule().frame(width: 1.6, height: 8)
                    Capsule().frame(width: 1.6, height: 4.5)
                }
            default:
                EmptyView()
            }
        }
        .foregroundStyle(Theme.Palette.onAccent)
        .frame(width: 13.6, height: 13.6)
        .background(Circle().fill(state.dot))
        .overlay(Circle().stroke(.white, lineWidth: 1.2))
        .transition(.scale.combined(with: .opacity))
    }
}

/// Halo uses an open ring with a contrasting keyline and a fixed centre dot.
/// Only the surrounding effects and the status badge move relative to the dot.
public struct BuddyView: View {
    public let state: BuddyState
    public var micLevel: Double = 0
    public var shake: CGFloat = 0
    public var time: Double = 0
    public var breath: Double = 0
    public var burst: Double? = nil  // seconds since a done burst started

    public init(state: BuddyState, micLevel: Double = 0, time: Double = 0, breath: Double = 0,
                burst: Double? = nil, shake: CGFloat = 0) {
        self.state = state
        self.micLevel = micLevel
        self.time = time
        self.breath = breath
        self.burst = burst
        self.shake = shake
    }

    private var ring: some View {
        let diameter = Theme.Buddy.ringDiameter
        return ZStack {
            if Theme.Accessibility.increaseContrast {
                Circle().stroke(.black.opacity(0.85), lineWidth: 6.4)
            }
            Circle().stroke(.white, lineWidth: Theme.Buddy.keylineWidth)
            Circle().stroke(state.dot, lineWidth: Theme.Buddy.ringWidth)
        }
        .frame(width: diameter, height: diameter)
        .overlay {
            if state == .thinking && !Theme.Motion.reduce {
                ShimmerBand(time: time)
                    .mask(Circle().stroke(.white, lineWidth: Theme.Buddy.ringWidth).frame(width: diameter, height: diameter))
            }
        }
    }

    public var body: some View {
        let reduce = Theme.Motion.reduce
        ZStack {
            if state == .listening {
                Circle().stroke(state.dot, lineWidth: 1.4)
                    .frame(width: 27, height: 27)
                    .scaleEffect(reduce ? 1 : 1 + min(1, max(0, micLevel)) * 0.75)
                    .opacity(0.25 + min(1, max(0, micLevel)) * 0.4)
            }
            if !reduce, let b = burst, b >= 0, b < 0.6 {
                Circle().stroke(Theme.Palette.success, lineWidth: 1.6)
                    .frame(width: 26, height: 26)
                    .scaleEffect(1 + b / 0.6)
                    .opacity(0.55 * (1 - b / 0.6))
            }
            ring.scaleEffect(reduce ? 1 : 1 + 0.03 * breath)
            Circle().fill(.white).frame(width: Theme.Buddy.dotOutline, height: Theme.Buddy.dotOutline)
            Circle().fill(state.dot).frame(width: Theme.Buddy.dotDiameter, height: Theme.Buddy.dotDiameter)
            switch state {
            case .listening, .waiting, .paused, .done, .error:
                BuddyGlyph(state: state)
                    .offset(x: 10 + (reduce ? 0 : shake * 0.35), y: 8)
            default:
                EmptyView()
            }
        }
        .frame(width: Theme.Buddy.size, height: Theme.Buddy.size)
        .compositingGroup()
        .shadow(color: .black.opacity(0.27), radius: 1.6, y: 0.7)
        .shadow(color: .black.opacity(0.11), radius: 2, y: 2)
        .animation(reduce ? nil : .easeOut(duration: Theme.Duration.fast), value: state)
        .accessibilityHidden(true)
    }
}

/// A subtle light shimmer sweeping across at 115 degrees while thinking.
struct ShimmerBand: View {
    let time: Double
    var body: some View {
        let phase: Double = time.truncatingRemainder(dividingBy: 1.2) / 1.2
        let colors: [Color] = [Color.clear, Color.white.opacity(0.55), Color.clear]
        let x: CGFloat = -24 + 48 * CGFloat(phase)
        return LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
            .frame(width: 12, height: 48)
            .rotationEffect(.degrees(25))
            .offset(x: x)
            .frame(width: 28, height: 28)
    }
}

/// Capsule under the buddy: status dot, word, stop button.
/// Uses AI Station Alpha's bordered status language (border marks warning/error/done).
public struct LabelPill: View {
    public let state: BuddyState
    public let text: String
    public var time: Double = 0
    public var onStop: () -> Void

    public init(state: BuddyState, text: String, time: Double = 0, onStop: @escaping () -> Void) {
        self.state = state
        self.text = text
        self.time = time
        self.onStop = onStop
    }

    var pillBorder: Color? {
        switch state {
        case .waiting, .paused: return Theme.Palette.warning
        case .error: return Theme.Palette.danger
        case .done: return Theme.Palette.success
        default: return nil
        }
    }

    public var body: some View {
        HStack(spacing: 7) {
            Circle().fill(state.dot).frame(width: 6, height: 6)
                .opacity(state == .listening ? 0.5 + 0.5 * cos(2 * .pi * time / 1.2) : 1)
            labelText
            Button(action: onStop) {
                ZStack {
                    Circle().fill(Theme.Palette.surfaceMuted)
                    RoundedRectangle(cornerRadius: 1.5).fill(Theme.Palette.ink).frame(width: 6.5, height: 6.5)
                }
                .frame(width: 18, height: 18)
                .overlay(Circle().stroke(Theme.Palette.hairline, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop task")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 26)
        .floatingSurface(Capsule(), material: .ultraThinMaterial, borderColor: pillBorder)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Voice Station, \(text)")
    }

    @ViewBuilder var labelText: some View {
        let t = Text(text).font(Theme.Typography.label).foregroundStyle(Theme.Palette.ink)
        if state == .thinking && !Theme.Motion.reduce {
            let phase = time.truncatingRemainder(dividingBy: 1.1) / 1.1
            t.overlay(
                LinearGradient(stops: [.init(color: .clear, location: max(0, phase - 0.25)),
                                       .init(color: Theme.Palette.action, location: phase),
                                       .init(color: .clear, location: min(1, phase + 0.25))],
                               startPoint: .leading, endPoint: .trailing)
                    .mask(t)
            )
        } else {
            t.contentTransition(.interpolate)
        }
    }
}

/// Countdown ring + summary + Cancel / Now. Replaces the label pill.
public struct ConfirmPill: View {
    public let summary: String
    public let remaining: Double
    public let total: Double
    public var hovering = false
    public var onApprove: (BuddyModel.ConfirmSource) -> Void
    public var onCancel: () -> Void

    public init(summary: String, remaining: Double, total: Double, hovering: Bool = false,
                onApprove: @escaping (BuddyModel.ConfirmSource) -> Void, onCancel: @escaping () -> Void)
    {
        self.summary = summary
        self.remaining = remaining
        self.total = total
        self.hovering = hovering
        self.onApprove = onApprove
        self.onCancel = onCancel
    }

    public var body: some View {
        let secs = Int(remaining.rounded(.up))
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(hovering ? Theme.Palette.warning.opacity(0.28) : Theme.Palette.hairlineStrong, lineWidth: 2)
                Circle().trim(from: 0, to: total > 0 ? remaining / total : 0)
                    .stroke(Theme.Palette.warning, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(secs)").font(Theme.Typography.monoStrong.monospacedDigit()).foregroundStyle(Theme.Palette.ink)
            }
            .frame(width: 22, height: 22)
            Text(summary).font(Theme.Typography.label).foregroundStyle(Theme.Palette.ink).lineLimit(1)
            Text("in \(secs) s").font(Theme.Typography.callout.monospacedDigit()).foregroundStyle(Theme.Palette.ink3)
            Rectangle().fill(Theme.Palette.hairlineStrong).frame(width: 1, height: 16)
            Button("Cancel", action: onCancel)
                .buttonStyle(PillTextButton(foreground: Theme.Palette.ink, background: Theme.Palette.surfaceMuted, border: Theme.Palette.hairline))
                .keyboardShortcut(.cancelAction)
            // No Return shortcut: a Return still on its way from the agent's
            // own typed line must never approve. Esc still cancels.
            Button("Now") { onApprove(Self.buttonSource()) }
                .buttonStyle(PillTextButton(foreground: Theme.Palette.onAccent, background: Theme.Palette.action, border: nil))
        }
        .padding(.leading, 7)
        .padding(.trailing, 6)
        .frame(height: 36)
        .floatingSurface(Capsule(), material: .ultraThinMaterial)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Voice Station wants to \(summary.lowercased()) in \(secs) seconds")
        .accessibilityAction(named: "Cancel", onCancel)
        .accessibilityAction(named: "Do it now") { onApprove(.accessibility) }
    }

    /// A click, or a key on the focused button (full keyboard access).
    static func buttonSource() -> BuddyModel.ConfirmSource {
        switch (NSApp as NSApplication?)?.currentEvent?.type {
        case .keyDown?, .keyUp?: return .key
        default: return .click
        }
    }
}

struct PillTextButton: ButtonStyle {
    let foreground: Color
    let background: Color
    let border: Color?
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.label)
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(background))
            .overlay {
                if let border { Capsule().stroke(border, lineWidth: 1) }
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Capsule())
    }
}

/// Rounded bubble with a tail toward the buddy.
public struct BubbleShape: Shape {
    public var tailOnLeft: Bool
    public func path(in r: CGRect) -> Path {
        let tail: CGFloat = 8
        let rect = CGRect(x: tailOnLeft ? r.minX + tail : r.minX, y: r.minY, width: r.width - tail, height: r.height)
        var p = Path(roundedRect: rect, cornerRadius: min(Theme.Radius.bubble, rect.height / 2), style: .continuous)
        let cy = r.midY
        if tailOnLeft {
            p.move(to: CGPoint(x: rect.minX + 1, y: cy - 5))
            p.addQuadCurve(to: CGPoint(x: r.minX, y: cy), control: CGPoint(x: rect.minX - 2, y: cy - 1))
            p.addQuadCurve(to: CGPoint(x: rect.minX + 1, y: cy + 5), control: CGPoint(x: rect.minX - 2, y: cy + 1))
        } else {
            p.move(to: CGPoint(x: rect.maxX - 1, y: cy - 5))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: cy), control: CGPoint(x: rect.maxX + 2, y: cy - 1))
            p.addQuadCurve(to: CGPoint(x: rect.maxX - 1, y: cy + 5), control: CGPoint(x: rect.maxX + 2, y: cy + 1))
        }
        return p
    }
}

public struct SpeechBubble: View {
    public let bubble: BuddyModel.Bubble
    public let time: Double
    public let tailOnLeft: Bool

    public var body: some View {
        let shown = String(bubble.text.prefix(bubble.visible(at: time)))
        HStack(spacing: 1) {
            Text(shown)
                .font(Theme.Typography.bubble)
                .foregroundStyle(bubble.style == .transcript ? Theme.Palette.ink2 : Theme.Palette.ink)
            if bubble.style == .transcript {
                Rectangle().fill(Theme.Palette.action).frame(width: 1.5, height: 14)
                    .opacity(time.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : 0)
            }
        }
        .lineLimit(4)
        .frame(maxWidth: 240 - 24, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 9)
        .padding(.leading, 12 + (tailOnLeft ? 8 : 0))
        .padding(.trailing, 12 + (tailOnLeft ? 0 : 8))
        .floatingSurface(BubbleShape(tailOnLeft: tailOnLeft), material: .regularMaterial)
        .opacity(bubble.opacity(at: time))
        .offset(y: -4 * (1 - bubble.opacity(at: time)))
        .accessibilityHidden(true)
    }
}
