import AppKit
import SwiftUI
import Testing
@testable import VoiceStationClient

/// Check the visible pointer in addition to the model's target coordinates.
@MainActor
struct HaloCursorTests {
    @Test func brandMarkUsesTheCursorRingAndDotAtEveryHeaderSize() throws {
        for side in [16, 20, 24, 38] {
            let size = CGSize(width: side, height: side)
            let image = try #require(DrawShots.render(HaloMark(size: CGFloat(side)), size: size, scale: 2))
            let bitmap = NSBitmapImageRep(cgImage: image)
            func pixel(_ dx: Double) throws -> NSColor {
                let x = Int(Double(side) * (1 + dx / 14))
                return try #require(bitmap.colorAt(x: x, y: side)?.usingColorSpace(.sRGB))
            }
            for dx in [-10.1, 0, 10.1] {
                let color = try pixel(dx)
                #expect(color.alphaComponent > 0.9 && color.blueComponent > color.redComponent + 0.5)
            }
            for dx in [-6.0, 6.0] {
                let gap = try pixel(dx)
                #expect(gap.alphaComponent < 0.20)
            }
        }
    }

    @Test func openRingAndFixedDotAcrossStates() throws {
        #expect(Theme.Buddy.tip == CGPoint(x: 14, y: 14))
        #expect(Theme.Buddy.tipToCenter == .zero)
        for state in BuddyState.allCases {
            for scale: CGFloat in [1, 2] {
                let view = BuddyView(state: state, micLevel: 0.6, time: 0.4, breath: 1, shake: 6)
                let size = CGSize(width: 56, height: 56)
                let image = try #require(DrawShots.render(view, size: size, scale: scale))
                let bitmap = NSBitmapImageRep(cgImage: image)
                let mid = Int(28 * scale)
                func alpha(_ dx: Int) -> CGFloat {
                    bitmap.colorAt(x: mid + Int(scale) * dx, y: mid)?.alphaComponent ?? 0
                }
                #expect(alpha(0) > 0.95, "Visible centre for \(state)")
                #expect(alpha(-6) < 0.65 && alpha(5) < 0.65, "Open centre for \(state)")
                #expect(alpha(-11) > 0.9 && alpha(10) > 0.9, "Ring for \(state)")
            }
        }
    }

    @Test func overlayLandsOnTargetOnOffsetDisplay() throws {
        let model = BuddyModel()
        let origin = CGPoint(x: -1600, y: 70)
        let size = CGSize(width: 160, height: 160)
        model.state = .working
        model.fly(to: CGPoint(x: origin.x + 80, y: origin.y + 80))
        model.advance(pointer: .zero, now: BuddyModel.now + 2)
        let view = OverlayRootView(model: model, origin: origin, size: size)
        let image = try #require(DrawShots.render(view, size: size, scale: 2))
        let bitmap = NSBitmapImageRep(cgImage: image)
        let dot = try #require(bitmap.colorAt(x: 160, y: 160)?.usingColorSpace(.sRGB))
        #expect(dot.alphaComponent > 0.95)
        #expect(max(dot.redComponent, dot.greenComponent, dot.blueComponent)
            - min(dot.redComponent, dot.greenComponent, dot.blueComponent) > 0.03)
        #expect((bitmap.colorAt(x: 172, y: 160)?.alphaComponent ?? 1) < 0.65)
    }

    @Test func parkingPointUsesTheUsableAreaAndQuartzOrigin() {
        let frame = CGRect(x: -1600, y: 80, width: 1600, height: 900)
        let visible = CGRect(x: -1600, y: 150, width: 1540, height: 795)
        let origin = CGPoint(x: -1600, y: -300)
        let point = OverlayController.parkingPoint(frame: frame, visible: visible, origin: origin)
        #expect(point == CGPoint(x: -204, y: 426))
        let tiny = CGRect(x: 0, y: 0, width: 200, height: 160)
        #expect(OverlayController.parkingPoint(frame: tiny, visible: tiny, origin: .zero)
            == CGPoint(x: 100, y: 80))
    }

    @Test func switchingFollowParksAndResumesWithoutLosingGuidance() {
        let model = BuddyModel()
        let home = CGPoint(x: 1180, y: 720)
        let target = CGPoint(x: 402, y: 300)
        let mouse = CGPoint(x: 170, y: 110)
        model.parkingPoint = home
        model.barPresented = true
        model.followPointer = false
        #expect(model.showsPointer && model.pose.tip == home)
        model.advance(pointer: mouse)
        #expect(model.pose.tip == home)
        model.followPointer = true
        let now = BuddyModel.now
        for frame in 1...120 {
            model.advance(pointer: mouse, now: now + Double(frame) / 60)
        }
        #expect(abs(model.pose.tip.x - mouse.x - Theme.Buddy.restOffset.width) < 0.1)
        #expect(abs(model.pose.tip.y - mouse.y - Theme.Buddy.restOffset.height) < 0.1)
        model.point(to: target, hold: 5)
        model.followPointer = false
        model.advance(pointer: .zero, now: now + 3)
        #expect(model.pose.tip == target)
        let newHome = CGPoint(x: 920, y: 620)
        model.parkingPoint = newHome
        #expect(model.pose.tip == target)
        model.advance(pointer: .zero, now: now + 8)
        model.advance(pointer: mouse, now: now + 8.1)
        #expect(model.pose.tip == newHome)
        model.visible = false
        model.followPointer = true
        #expect(!model.showsPointer)
    }

    @Test func cancelledSafetyPreviewReturnsToParkedPosition() {
        let model = BuddyModel()
        let home = CGPoint(x: 980, y: 510)
        let target = CGPoint(x: 444, y: 222)
        model.parkingPoint = home
        model.preview(to: target)
        model.followPointer = false
        model.advance(pointer: .zero, now: BuddyModel.now + 2)
        model.advance(pointer: .zero, now: BuddyModel.now + 3)
        #expect(model.pose.tip == target)
        model.cancelPreview(pointer: CGPoint(x: 60, y: 60))
        model.advance(pointer: .zero, now: BuddyModel.now + 5)
        #expect(model.pose.tip == home && !model.previewing)
        #expect(model.ripple == nil)
    }
}
