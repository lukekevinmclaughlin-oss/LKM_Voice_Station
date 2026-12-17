import AppKit
import VoiceStationClient
import VoiceStationCore
import SwiftUI

// Architectural diagram art for the onboarding stage tray (adapts cleanly to Light and Manta Black).
// All of it is hidden from VoiceOver; every fact it shows is also in text.

/// Bordered recipient chip on the architectural stage tray.
private struct StageChip: View {
    let text: String
    var icon: String?
    var on = false
    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(on ? OB.ok : OB.action) }
            Text(text).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(OB.ink)
            if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(OB.ok) }
        }
        .padding(.horizontal, 12).frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(OB.surface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(on ? OB.ok : OB.action, lineWidth: 1.2))
        .fixedSize()
    }
}

/// A clean framed miniature app window on the stage tray.
private struct MiniWindow<Content: View>: View {
    var width: CGFloat
    var height: CGFloat
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) {
                    Circle().fill(Color(nsColor: NSColor(hex: $0))).frame(width: 7.5, height: 7.5)
                }
            }
            .padding(.leading, 10).padding(.top, 9)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(OB.surface))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(OB.lineStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
    }
}

private func lines(_ widths: [CGFloat]) -> some View {
    VStack(alignment: .leading, spacing: 7) {
        ForEach(widths.indices, id: \.self) { i in
            Capsule().fill(OB.lineStrong).frame(width: widths[i], height: 4.5)
        }
    }
}

struct ShareArt: View {
    let recipients: [String]
    let privateApp: String?
    var body: some View {
        HStack(spacing: 22) {
            ZStack {
                if privateApp != nil {
                    // Every other window is blacked out before anything is sent.
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.86))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(OB.lineStrong, lineWidth: 1))
                        .frame(width: 150, height: 96).offset(x: -46, y: -16)
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.86))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(OB.lineStrong, lineWidth: 1))
                        .frame(width: 120, height: 80).offset(x: 62, y: 24)
                }
                MiniWindow(width: 190, height: 108) {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 5).fill(OB.muted).frame(width: 54, height: 68)
                        lines([96, 80, 104, 60])
                    }
                    .padding(10)
                }
                Text(privateApp.map { "Only \($0)" } ?? "Your screen")
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(OB.ink)
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(OB.surface))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(OB.lineStrong, lineWidth: 1))
                    .offset(y: 60)
            }
            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill(OB.action.opacity(0.35 + Double(i) * 0.2)).frame(width: 5, height: 5)
                }
                Image(systemName: "arrow.right").font(.system(size: 12, weight: .bold)).foregroundStyle(OB.action)
            }
            VStack(alignment: .leading, spacing: 8) {
                if recipients.isEmpty {
                    StageChip(text: "This Mac only", icon: "desktopcomputer", on: true)
                } else {
                    ForEach(recipients.prefix(3), id: \.self) { StageChip(text: $0, icon: "building.2") }
                }
            }
        }
    }
}

struct PermissionsArt: View {
    let granted: [Bool]
    var body: some View {
        HStack(spacing: 24) {
            tile("hand.tap", "Act", granted[0])
            tile("rectangle.dashed.badge.record", "See", granted[1])
            tile("mic", "Hear", granted[2])
        }
    }

    func tile(_ icon: String, _ word: String, _ on: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(on ? OB.ok : OB.action)
                .frame(width: 68, height: 68)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(OB.surface))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(on ? OB.ok : OB.lineStrong, lineWidth: on ? 1.5 : 1))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle.dashed")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(on ? OB.ok : OB.ink2)
                        .background(Circle().fill(OB.surface))
                        .offset(x: 6, y: -6)
                }
            Text(word)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(OB.ink)
                .padding(.horizontal, 9).frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(OB.surface))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(OB.line, lineWidth: 1))
        }
    }
}

/// The practice directory with the cobalt Drop doing the search (first try).
struct PracticeStage: View {
    let phase: GuidePhase

    // Stage coordinates (720 x 168): the card's search field and button
    static let card = CGRect(x: 150, y: 20, width: 380, height: 128)
    static let field = CGPoint(x: 150 + 16 + 150, y: 20 + 14 + 17 + 10 + 14)
    static let search = CGPoint(x: 150 + 16 + 230 + 8 + 66, y: 20 + 14 + 17 + 10 + 20)
    static let rest = CGPoint(x: 610, y: 114)

    var query: String { phase.rawValue >= GuidePhase.typing.rawValue ? "Jev" : "" }
    var result: String { phase == .done ? "Results for Jev: Jev Lindqvist" : "No search yet" }

    var target: CGPoint {
        switch phase {
        case .idle, .asked: return Self.rest
        case .clickField, .typing: return Self.field
        case .pressSearch, .done: return Self.search
        }
    }

    var buddy: BuddyState {
        switch phase {
        case .idle: return .idle
        case .asked: return .thinking
        case .clickField, .typing, .pressSearch: return .working
        case .done: return .done
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 5) {
                    ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) {
                        Circle().fill(Color(nsColor: NSColor(hex: $0))).frame(width: 8, height: 8)
                    }
                    Text("Practice: Directory").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(OB.ink).padding(.leading, 6)
                }
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(OB.ink2)
                        Text(query.isEmpty ? "Search people" : query).font(.system(size: 12.5))
                            .foregroundStyle(query.isEmpty ? OB.ink2 : OB.ink)
                        Spacer()
                    }
                    .padding(.horizontal, 9).frame(width: 230, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(OB.card))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(phase == .clickField || phase == .typing ? OB.action : OB.lineStrong,
                                lineWidth: phase == .clickField || phase == .typing ? 2 : 1))
                    Text("Search").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(OB.ink)
                        .frame(width: 76, height: 28)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(OB.muted))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(phase == .pressSearch ? OB.action : OB.lineStrong,
                                    lineWidth: phase == .pressSearch ? 2 : 1))
                }
                HStack(spacing: 6) {
                    if phase == .done {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(OB.ok)
                    }
                    Text(result).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(phase == .done ? OB.ok : OB.ink2)
                }
            }
            .padding(.horizontal, 16).padding(.top, 14)
            .frame(width: Self.card.width, height: Self.card.height, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(OB.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(OB.lineStrong, lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
            .offset(x: Self.card.minX, y: Self.card.minY)

            if phase == .asked {
                Text("\u{201C}Search the directory for Jev\u{201D}")
                    .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(OB.ink)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(OB.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(OB.lineStrong, lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                    .fixedSize()
                    .offset(x: 470, y: 62)
            }
            // The Drop's tip sits on the target.
            BuddyView(state: buddy).scaleEffect(1.35)
                .frame(width: 28, height: 28)
                .offset(x: target.x - 4, y: target.y - 4)
            if phase.running && phase != .asked {
                Text(phase.caption).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(OB.actionText)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Capsule().fill(OB.action))
                    .fixedSize()
                    .offset(x: target.x + 30, y: target.y + 22)
            }
        }
        .frame(width: 720, height: OnboardingView.practiceHeight)
    }
}
