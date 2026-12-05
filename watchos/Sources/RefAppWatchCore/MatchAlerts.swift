import Foundation

/// The vibrations the live screen gives during a half. Watch-only: not part of the protocol.
public enum MatchAlert: Sendable { case warning, regularEnd, addedTimeUp }

/// The added time the referee announced for one period, in whole minutes.
public struct AddedTime: Codable, Equatable, Sendable {
    public let period: MatchPeriod
    public let minutes: Int

    public init(period: MatchPeriod, minutes: Int) {
        self.period = period
        self.minutes = minutes
    }
}

/// Substitution limits the referee set for the match; same rule as the phone and the other watches.
public enum SubstitutionLimits {
    /// Substitutions entered this close to the side's previous one share its stoppage.
    public static let windowSeconds: TimeInterval = 120

    /// Why one more substitution for `side` at `now` breaks the limits, or nil. Half-time
    /// substitutions count toward the total but use no in-play stoppage.
    public static func warning(_ events: [MatchEvent], side: MatchSide, now: Date, maxSubstitutions: Int?, maxWindows: Int?) -> String? {
        var count = 0
        var windows = 0
        var inBreak = true
        var lastAt: Date?
        for event in MatchEngine.activeEvents(events) {
            switch event.payload {
            case .periodStarted: inBreak = false; lastAt = nil
            case .periodEnded: inBreak = true; lastAt = nil
            case .substitution(let subSide, _, _) where subSide == side:
                count += 1
                guard !inBreak else { continue }
                if lastAt.map({ event.occurredAt.timeIntervalSince($0) > windowSeconds }) ?? true { windows += 1 }
                lastAt = event.occurredAt
            default: break
            }
        }
        if let maxSubstitutions, count >= maxSubstitutions { return "Değişiklik hakkı doldu (\(count)/\(maxSubstitutions))." }
        let opensWindow = !inBreak && (lastAt.map { now.timeIntervalSince($0) > windowSeconds } ?? true)
        if let maxWindows, opensWindow, windows >= maxWindows {
            return "Oyun içindeki \(maxWindows) değişiklik duruşu kullanıldı. Devre arasında değişiklik yapılabilir."
        }
        return nil
    }
}

/// Same rules as the Wear OS core's MatchAlerts and the Garmin Alerts module.
public enum MatchAlerts {
    public static let warningSeconds: TimeInterval = 120
    public static let addedMinutes = Array(1...10)

    /// Seconds on the match clock where the period's regular time ends; nil outside a half.
    public static func regularEnd(_ period: MatchPeriod, halfMinutes: Int = MatchEngine.defaultHalfMinutes) -> TimeInterval? {
        switch period {
        case .firstHalf, .secondHalf, .extraTimeFirst, .extraTimeSecond: MatchEngine.periodBoundary(period, halfMinutes)
        default: nil
        }
    }

    /// The added time when it belongs to the period being played.
    public static func current(_ clock: MatchClockState, _ added: AddedTime?) -> AddedTime? {
        guard let added, added.period == clock.period, !clock.isFinished else { return nil }
        return added
    }

    /// Played seconds of added time left, never below zero; nil when none was set for this period.
    public static func addedRemaining(_ clock: MatchClockState, _ added: AddedTime?, halfMinutes: Int = MatchEngine.defaultHalfMinutes) -> TimeInterval? {
        guard let set = current(clock, added), let end = regularEnd(clock.period, halfMinutes: halfMinutes) else { return nil }
        return max(0, end + TimeInterval(set.minutes * 60) - clock.displayTime)
    }

    /// The alert due at this moment, the latest one first. The caller fires each
    /// (period, alert) once, so an alert that is already past simply stays due.
    public static func due(_ clock: MatchClockState, _ added: AddedTime?, halfMinutes: Int = MatchEngine.defaultHalfMinutes) -> MatchAlert? {
        guard clock.isRunning, let end = regularEnd(clock.period, halfMinutes: halfMinutes) else { return nil }
        if let remaining = addedRemaining(clock, added, halfMinutes: halfMinutes), remaining <= 0 { return .addedTimeUp }
        if clock.displayTime >= end { return .regularEnd }
        if clock.displayTime >= end - warningSeconds { return .warning }
        return nil
    }
}
