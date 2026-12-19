import AppKit
import SwiftUI
import Foundation
import Testing
@testable import VoiceStationApp

@Test func barSnapsInsideEveryDisplayAndKeepsTheSameTopEdge() {
    for frame in [CGRect(x: -1600, y: 120, width: 1600, height: 900),
                  CGRect(x: 0, y: 48, width: 1512, height: 891),
                  CGRect(x: 1512, y: -280, width: 288, height: 480)] {
        for position in BarPosition.allCases {
            let open = position.frame(in: frame, expanded: true)
            let folded = position.frame(in: frame, expanded: false)
            #expect(frame.contains(open) && frame.contains(folded))
            #expect(open.maxY == folded.maxY && open.maxY == frame.maxY - 9)
            if frame.width > 600 { #expect(BarPosition.closest(to: open.midX, in: frame) == position) }
        }
    }
}

@MainActor @Test func barOpensWithNativeInputAndPreservesDraftWhenHidden() throws {
    _ = NSApplication.shared
    guard !NSScreen.screens.isEmpty else { return }
    let state = onboardingState()
    let bar = StationBarController(state: state)
    defer { bar.hide(); bar.panel.contentView = nil }
    state.draft = "Put the legend on the right"
    bar.open()
    #expect(bar.panel.contentView is NSHostingView<StationBar>)
    #expect(bar.panel.isVisible && bar.panel.frame.width > 100)
    bar.panel.contentView?.layoutSubtreeIfNeeded()
    #expect(bar.panel.contentView?.bounds.width == bar.panel.frame.width)
    #expect(bar.panel.contentView?.bounds.height == bar.panel.frame.height)
    #expect(state.overlay.model.barPresented)
    bar.hide()
    #expect(!state.overlay.model.barPresented)
    bar.open()
    #expect(state.draft == "Put the legend on the right")
    #expect(!state.micOpen)
}

@Test func localLimitsResetAndRequireHalfwayAcknowledgement() {
    var meter = LiveAllowance()
    let now = Date(timeIntervalSince1970: 100)
    #expect(meter.record(0, at: now, period: 18000, limit: 10) == .available)
    #expect(meter.record(300, at: now.addingTimeInterval(300), period: 18000, limit: 10) == .halfway)
    #expect(meter.tenth == 5)
    meter.acknowledged = true
    #expect(meter.record(100, at: now.addingTimeInterval(400), period: 18000, limit: 10) == .available)
    #expect(meter.record(200, at: now.addingTimeInterval(600), period: 18000, limit: 10) == .exhausted)
    #expect(meter.record(0, at: now.addingTimeInterval(18000), period: 18000, limit: 10) == .available)
    #expect(!meter.acknowledged && meter.used == 0)
}

@MainActor @Test func localLimitsPreserveDraftAndNeverStartTheMicrophone() {
    let state = onboardingState()
    let now = Date()
    state.draft = "Send later"
    state.fiveHourLimit = 5
    state.weeklyLimit = 15
    state.lastUsageTick = now.addingTimeInterval(-151)
    #expect(!state.checkAllowance(now: now))
    #expect(state.canExtend && state.allowancePrompt != nil)
    state.acknowledgeAllowance()
    #expect(state.checkAllowance(now: now))
    #expect(!state.micOpen && state.draft == "Send later")
    #expect(!state.checkAllowance(now: now.addingTimeInterval(150)))
    #expect(!state.canExtend)
    state.acknowledgeAllowance()
    #expect(state.allowancePrompt != nil)
}

@MainActor @Test func clearDrawingsOnlyTargetsTheOverlayForAnExactCommand() {
    #expect(AppState.clearsDrawings("Clear the drawings!"))
    #expect(AppState.clearsDrawings("Can you please clear the pointer?"))
    #expect(AppState.clearsDrawings("Dismiss your note"))
    #expect(!AppState.clearsDrawings("Clear my notes"))
    #expect(!AppState.clearsDrawings("clear drawings from the report"))
    #expect(!AppState.clearsDrawings("type clear drawings"))
    let state = onboardingState()
    state.draft = "Clear all drawings"
    state.ensureBrain = { _, _ in Issue.record("Clearing an overlay tried to start the brain") }
    state.ask(state.draft)
    #expect(state.draft.isEmpty && state.session == nil)
}


@Test func localAnswerTimingIgnoresRepeatedEventsAndCancelledTasks() {
    var timer = LocalReplyTiming()
    timer.update(id: "a", state: "active", at: 1)
    timer.update(id: "a", state: "active", at: 2)
    timer.answer(at: 3.25)
    timer.answer(at: 4)
    timer.update(id: "a", state: "done", at: 5)
    #expect(timer.seconds == 2.25)
    timer.update(id: "b", state: "active", at: 6)
    #expect(timer.seconds == nil)
    timer.update(id: "b", state: "stopped", at: 7)
    timer.answer(at: 8)
    #expect(timer.seconds == nil)
    timer.update(id: "c", state: "active", at: 9)
    timer.update(id: "b", state: "done", at: 10)
    timer.answer(at: 11)
    #expect(timer.seconds == 2)
}

@Test func localWordTimingIsSeparateFromAnswerTimingAndExpiresOnCancel() {
    var timer = LocalReplyTiming()
    timer.draft(at: 0)
    #expect(timer.draftSeconds == nil)
    timer.update(id: "a", state: "active", at: 1)
    timer.draft(at: 1.5)
    timer.draft(at: 2)
    #expect(timer.draftSeconds == 0.5 && timer.seconds == nil)
    timer.answer(at: 3)
    timer.update(id: "a", state: "done", at: 4)
    #expect(timer.draftSeconds == 0.5 && timer.seconds == 2)
    timer.update(id: "b", state: "active", at: 5)
    #expect(timer.draftSeconds == nil && timer.seconds == nil)
    timer.draft(at: 6)
    timer.update(id: "b", state: "stopped", at: 7)
    timer.draft(at: 8)
    #expect(timer.draftSeconds == nil && timer.seconds == nil)
}

@MainActor @Test func followCursorMenuAndAppShareOneSavedSetting() throws {
    _ = NSApplication.shared
    let suite = "com.lkm.voice-station.tests.follow." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let state = AppState(store: defaults)
    let delegate = AppDelegate(state: state)
    #expect(!state.followCursor && !state.overlay.model.followPointer)
    let menu = delegate.statusMenu()
    let item = try #require(menu.item(withTitle: CursorFollowToggle.title))
    #expect(item.state == .off)
    menu.performActionForItem(at: menu.index(of: item))
    #expect(item.state == .on && state.followCursor && state.overlay.model.followPointer)
    #expect(delegate.statusMenu(forDock: true).item(withTitle: CursorFollowToggle.title)?.state == .on)
    let restored = AppState(store: defaults)
    #expect(restored.followCursor && restored.overlay.model.followPointer)
    state.followCursor = false
    #expect(delegate.statusMenu().item(withTitle: CursorFollowToggle.title)?.state == .off)
    #expect(!AppState(store: defaults).followCursor)
    #expect(state.showBuddy && !state.micOpen)
}


@Test func localPlaybackTimingIsBoundToOneReplyAndTheRollingWindowIsLimited() {
    var timer = LocalReplyTiming()
    timer.update(id: "first", state: "active", at: 5)
    timer.answer(at: 6)
    timer.update(id: "first", state: "done", at: 6)
    timer.playback(id: "first", at: 7)
    timer.playback(id: "first", at: 8)
    #expect(timer.voiceSeconds == 2)
    timer.update(id: "second", state: "active", at: 8)
    timer.playback(id: "first", at: 9)
    timer.update(id: "second", state: "stopped", at: 10)
    timer.playback(id: "second", at: 11)
    #expect(timer.voiceSeconds == nil)
    for index in 1...21 {
        timer.update(id: String(index), state: "active", at: 100)
        timer.answer(at: 100 + Double(index))
    }
    #expect(timer.sampleCount == 20)
    #expect(timer.median == 11.5)
}
