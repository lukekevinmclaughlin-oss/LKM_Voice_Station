import AppKit
import VoiceStationClient
import Testing
@testable import VoiceStationApp

@Test func connectedRestingLabelWithClosedMicShowsIdleTemplate() {
    let activity = MenuBarActivity(label: BuddyState(label: "Listening"), microphoneOpen: false)
    #expect(activity.displayLabel == .idle)
    #expect(!activity.isActive)
    #expect(StatusIcon.image(running: activity.isActive).isTemplate)
}

@Test(arguments: [BuddyState.idle, .listening])
func openMicShowsListeningEvenBeforeBrainUpdatesLabel(label: BuddyState) {
    let activity = MenuBarActivity(label: label, microphoneOpen: true)
    #expect(activity.displayLabel == .listening)
    #expect(activity.isActive)
}

@Test(arguments: [BuddyState.thinking, .working, .waiting])
func tasksKeepTheirStatusWithTheMicClosed(label: BuddyState) {
    let activity = MenuBarActivity(label: label, microphoneOpen: false)
    #expect(activity.displayLabel == label)
    #expect(activity.isActive)
}

@Test func pausedTaskKeepsItsLabelAndReflectsWhetherTheMicIsOpen() {
    let closed = MenuBarActivity(label: .paused, microphoneOpen: false)
    let open = MenuBarActivity(label: .paused, microphoneOpen: true)
    #expect(closed.displayLabel == .paused)
    #expect(!closed.isActive)
    #expect(open.isActive)
}

@MainActor @Test func haloKeepsItsCentreAndGapAcrossActivityChanges() throws {
    for active in [false, true] {
        let icon = StatusIcon.image(running: active)
        #expect(icon.isTemplate == !active)
        let data = try #require(icon.tiffRepresentation)
        let image = try #require(NSBitmapImageRep(data: data))
        let middle = image.pixelsWide / 2
        let scale = image.pixelsWide / 18
        func sample(_ dx: Int) throws -> NSColor {
            try #require(image.colorAt(x: middle + dx * scale, y: middle)?.usingColorSpace(.sRGB))
        }
        let dot = try sample(0)
        let opening = try sample(3)
        let ring = try sample(6)
        #expect(dot.alphaComponent > 0.9 && ring.alphaComponent > 0.8)
        #expect(opening.alphaComponent < 0.15)
        if active { #expect(dot.blueComponent > dot.redComponent + 0.5) }
    }
}
