import Foundation

/// A user-defined time allowance for this Mac. Store only elapsed seconds and
/// window boundaries. Each period begins with its first Live connection.
struct LiveAllowance: Codable, Equatable {
    enum Status: Equatable { case available, halfway, exhausted }

    var start: Date?
    var used: TimeInterval = 0
    var acknowledged = false
    var lastTenth = 0
    var minutes = 0

    mutating func record(_ seconds: TimeInterval, at now: Date, period: TimeInterval, limit: Int) -> Status {
        guard limit > 0 else { self = Self(); return .available }
        if minutes != limit || start == nil || now.timeIntervalSince(start ?? now) >= period {
            self = Self(start: now, minutes: limit)
        }
        used += max(0, seconds)
        if used >= Double(limit) * 60 { return .exhausted }
        if !acknowledged && used >= Double(limit) * 30 { return .halfway }
        return .available
    }

    var tenth: Int { minutes == 0 ? 0 : min(10, Int(used / Double(minutes * 6))) }
}

extension AppState {
    var hasTimeLimits: Bool { fiveHourLimit > 0 || weeklyLimit > 0 }

    func beginMetering() {
        guard live, liveStarted != nil, usageTimer == nil, hasTimeLimits else { return }
        lastUsageTick = Date()
        usageTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if !self.checkAllowance() { self.stop() }
        }
    }

    func endMetering() {
        usageTimer?.invalidate()
        usageTimer = nil
        if lastUsageTick != nil && allowancePrompt == nil { _ = checkAllowance() }
        lastUsageTick = nil
    }

    func limitsChanged() {
        allowancePrompt = nil
        if liveStarted != nil {
            if !checkAllowance() { stop() }
            else if hasTimeLimits { beginMetering() }
            else { endMetering() }
        }
    }

    @discardableResult
    func checkAllowance(now: Date = Date()) -> Bool {
        guard hasTimeLimits else { return true }
        let seconds = lastUsageTick.map { max(0, now.timeIntervalSince($0)) } ?? 0
        if lastUsageTick != nil { lastUsageTick = now }
        var pause: String?
        var warning: String?
        var notice: String?
        for (key, name, hours, limit) in [("fiveHourMeter", "5-hour", 5, fiveHourLimit),
                                         ("weeklyMeter", "weekly", 168, weeklyLimit)] {
            var meter = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(LiveAllowance.self, from: $0) } ?? LiveAllowance()
            let status = meter.record(seconds, at: now, period: Double(hours * 3600), limit: limit)
            if status == .exhausted { warning = "Local \(name) Live limit reached" }
            else if status == .halfway { pause = "Half of \(name) Live time used" }
            else if meter.tenth > meter.lastTenth { notice = "\(meter.tenth * 10)% of \(name) Live time used" }
            meter.lastTenth = meter.tenth
            defaults.set(try? JSONEncoder().encode(meter), forKey: key)
        }
        if let message = warning ?? pause {
            allowancePrompt = message
            canExtend = warning == nil
            showAllowance()
            return false
        }
        allowancePrompt = nil
        if let notice {
            usageNotice = notice
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                if self?.usageNotice == notice { self?.usageNotice = nil }
            }
        }
        return true
    }

    /// Keep a draft intact. Continuing never silently reopens the microphone
    /// or replays an action from a terminated conversation.
    func acknowledgeAllowance() {
        guard allowancePrompt != nil, canExtend else { return }
        for key in ["fiveHourMeter", "weeklyMeter"] {
            guard let data = defaults.data(forKey: key),
                  var meter = try? JSONDecoder().decode(LiveAllowance.self, from: data),
                  meter.tenth >= 5 else { continue }
            meter.acknowledged = true
            defaults.set(try? JSONEncoder().encode(meter), forKey: key)
        }
        allowancePrompt = nil
        usageNotice = nil
    }
}
