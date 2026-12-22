import Foundation

/// A pull request kept off the menu, and out of notifications, for a while or for good.
public struct Snooze: Codable, Sendable, Hashable {
    public let prURL: String
    /// When it comes back; nil when it's hidden until the snoozes are reset.
    public let until: Date?

    public init(prURL: String, until: Date?) {
        self.prURL = prURL
        self.until = until
    }

    public func isActive(at now: Date) -> Bool {
        until.map { $0 > now } ?? true
    }
}

/// How long "Snooze" hides a pull request, chosen in Settings.
public enum SnoozeDuration: String, Codable, Sendable, CaseIterable {
    case hour, twelveHours, day, threeDays, week, forever

    /// When a snooze made at `now` ends; nil for `forever`.
    public func until(from now: Date) -> Date? {
        let hour: TimeInterval = 60 * 60
        switch self {
        case .hour: return now.addingTimeInterval(hour)
        case .twelveHours: return now.addingTimeInterval(12 * hour)
        case .day: return now.addingTimeInterval(24 * hour)
        case .threeDays: return now.addingTimeInterval(3 * 24 * hour)
        case .week: return now.addingTimeInterval(7 * 24 * hour)
        case .forever: return nil
        }
    }

    /// "1 hour", "3 days", "Forever".
    public var title: String {
        switch self {
        case .hour: return "1 hour"
        case .twelveHours: return "12 hours"
        case .day: return "1 day"
        case .threeDays: return "3 days"
        case .week: return "1 week"
        case .forever: return "Forever"
        }
    }
}

extension PersistedState {
    /// Snoozes each PR for `duration` from `now`, replacing any snooze it already had.
    public mutating func snooze(_ urls: [String], for duration: SnoozeDuration, now: Date) {
        let urls = Set(urls)
        snoozes.removeAll { urls.contains($0.prURL) }
        let until = duration.until(from: now)
        snoozes += urls.sorted().map { Snooze(prURL: $0, until: until) }
    }

    /// The pull requests hidden at `now`.
    public func snoozedURLs(at now: Date) -> Set<String> {
        Set(snoozes.filter { $0.isActive(at: now) }.map(\.prURL))
    }

    /// Drops the snoozes that have ended, and those of pull requests Pullse no longer has
    /// anything about (`known`: open, in the history or followed for a deploy), so hidden
    /// PRs that were closed long ago don't pile up. True when anything was dropped.
    @discardableResult
    public mutating func pruneSnoozes(now: Date, known: Set<String>) -> Bool {
        let before = snoozes.count
        snoozes.removeAll { !$0.isActive(at: now) || !known.contains($0.prURL) }
        return snoozes.count != before
    }
}
