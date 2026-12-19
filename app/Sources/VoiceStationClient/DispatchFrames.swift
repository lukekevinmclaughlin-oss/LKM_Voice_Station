import Foundation
import VoiceStationCore

/// Frame metadata only. The capture callback updates this on the main queue.
/// The serial input queue checks it again immediately before posting input.
final class DispatchFrames: @unchecked Sendable {
    private let lock = NSLock()
    private var history: FrameHistory
    private var mapping: Mapping?
    private var blocked = false
    private var previousScopeEnd: UInt32?

    init(staleMs: Double) {
        history = FrameHistory(staleMs: staleMs)
    }

    /// Keep a barrier even after the same display or window returns.
    func suspend() {
        lock.withLock {
            blocked = true
            previousScopeEnd = history.latest?.seq ?? previousScopeEnd
        }
    }

    func record(_ frame: CapturedFrame) {
        lock.withLock {
            if let mapping, mapping != frame.mapping {
                previousScopeEnd = history.latest?.seq
            }
            blocked = false
            mapping = frame.mapping
            history.record(seq: frame.seq, ts: frame.captured ?? frame.ts, changedRect: frame.changedRect)
        }
    }

    func rejects(_ command: Command, seq: UInt32?, now: Double) -> Bool {
        // A release must always be possible. An inspect or copy uses pixels
        // from the original frame and has no pointer to validate.
        switch command {
        case .release, .releaseMouse, .inspect, .copyRegion, .clearInk: return false
        case .draw(let spec) where spec.nums.isEmpty && spec.element == nil: return false
        default: break
        }
        let spatial = command.point != nil || command.isShow
        guard spatial || command.isMutating || command.element != nil else { return false }
        return lock.withLock {
            if blocked { return true }
            guard let seq, let latest = history.latest else { return false }
            if let previousScopeEnd, seq <= previousScopeEnd { return true }
            // Never project an evicted or unknown coordinate onto a new view.
            guard seq <= latest.seq else { return true }
            if spatial && !history.entries.contains(where: { $0.seq == seq }) { return true }
            if let point = command.point, history.isStale(seq: seq, now: now, point: point) { return true }
            if case .drag(_, _, let x, let y) = command {
                return history.isStale(seq: seq, now: now, point: (x, y))
            }
            return false
        }
    }
}
