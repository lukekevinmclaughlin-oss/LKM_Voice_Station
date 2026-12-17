import AppKit
import SwiftUI

/// A self-contained backdrop for overlay demos and screenshots: an Altitude
/// sky with a small search card, so captures never include the user's own
/// windows. Used by `voice-station-client overlay-demo` and the app's onboarding preview.
public struct DemoStageView: View {
    @ObservedObject var card: DemoCard
    public init(card: DemoCard) { self.card = card }

    public var body: some View {
        ZStack {
            Theme.Palette.surfaceChrome
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Circle().fill(Color(nsColor: NSColor(hex: 0xFF5F57))).frame(width: 11, height: 11)
                    Circle().fill(Color(nsColor: NSColor(hex: 0xFEBC2E))).frame(width: 11, height: 11)
                    Circle().fill(Color(nsColor: NSColor(hex: 0x28C840))).frame(width: 11, height: 11)
                    Spacer()
                }
                Text("Directory").font(Theme.Typography.title).foregroundStyle(Theme.Palette.ink)
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.Palette.ink3)
                        Text(card.query.isEmpty ? "Search" : card.query)
                            .font(Theme.Typography.body)
                            .foregroundStyle(card.query.isEmpty ? Theme.Palette.ink3 : Theme.Palette.ink)
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .frame(width: 220, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(card.query.isEmpty ? Theme.Palette.hairlineStrong : Theme.Palette.action, lineWidth: card.query.isEmpty ? 1 : 1.5))
                    Text("Search").font(Theme.Typography.label).foregroundStyle(Theme.Palette.ink)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.surfaceSubtle))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.Palette.hairlineStrong, lineWidth: 1))
                }
                Text(card.result).font(Theme.Typography.mono).foregroundStyle(Theme.Palette.ink3)
                Spacer()
            }
            .padding(16)
            .frame(width: 360, height: 190)
            .background(
                RoundedRectangle(cornerRadius: 12).fill(Theme.Palette.surface)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.Palette.hairlineStrong, lineWidth: 1))
                    .shadow(color: Color(white: 0, opacity: 0.14), radius: 18, y: 10)
            )
            .offset(x: -60, y: -20)
        }
    }
}

public final class DemoCard: ObservableObject {
    @Published public var query = ""
    @Published public var result = "No search yet"
    public init() {}
}

/// Every buddy state side by side, with its pill, like the design strip.
public struct BuddySheetView: View {
    public init() {}
    let states: [(BuddyState, String, String)] = [
        (.idle, "Idle", "Follows your cursor"),
        (.listening, "Listening", "Rings follow your voice"),
        (.thinking, "Thinking", "A light shimmer"),
        (.working, "Working", "Flies, leaves a trail"),
        (.paused, "Paused", "Amber and still"),
        (.error, "Can't find Search", "One shake, plain words"),
        (.done, "Done", "Landed, verified"),
    ]

    public var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 12) {
                ForEach(states, id: \.0) { s in
                    VStack(spacing: 0) {
                        ZStack {
                            Theme.Palette.surfaceSunken
                            VStack(spacing: 14) {
                                BuddyView(state: s.0, micLevel: 0.45 + 0.35 * sin(t * 5), time: t, breath: 0)
                                    .scaleEffect(1.6)
                                    .frame(width: 48, height: 48)
                                if s.0 != .idle {
                                    LabelPill(state: s.0, text: s.1, time: t, onStop: {})
                                } else {
                                    Color.clear.frame(height: 26)
                                }
                            }
                        }
                        .frame(height: 120)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(s.0 == .error ? "Error" : s.1).font(Theme.Typography.headline).foregroundStyle(Theme.Palette.ink)
                            Text(s.2).font(Theme.Typography.callout).foregroundStyle(Theme.Palette.ink2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .topLeading)
                        .padding(10)
                    }
                    .frame(width: 150)
                    .background(Theme.Palette.surface)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(Theme.Palette.hairline, lineWidth: 1))
                }
            }
            .padding(16)
            .background(Theme.Palette.surfaceChrome)
        }
    }
}
