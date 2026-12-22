import Foundation
import Testing
@testable import PullseCore

private let hour: TimeInterval = 3_600
private let api1 = "https://github.com/acme/api/pull/1"
private let api2 = "https://github.com/acme/api/pull/2"

@Test(arguments: [
    (SnoozeDuration.hour, 1.0), (.twelveHours, 12), (.day, 24), (.threeDays, 72), (.week, 168),
])
func aSnoozeEndsAfterItsDuration(duration: SnoozeDuration, hours: Double) throws {
    var state = PersistedState()
    state.snooze([api1], for: duration, now: t0)
    #expect(state.snoozedURLs(at: t0.addingTimeInterval(hours * hour - 1)) == [api1])
    #expect(state.snoozedURLs(at: t0.addingTimeInterval(hours * hour)).isEmpty)
}

@Test func hidingForeverLastsUntilTheSnoozesAreReset() {
    var state = PersistedState()
    state.snooze([api1, api2], for: .forever, now: t0)
    #expect(state.snoozedURLs(at: t0.addingTimeInterval(1_000 * 24 * hour)) == [api1, api2])
}

@Test func snoozingAgainReplacesTheEarlierSnooze() {
    var state = PersistedState()
    state.snooze([api1], for: .forever, now: t0)
    state.snooze([api1], for: .hour, now: t0)
    #expect(state.snoozes == [Snooze(prURL: api1, until: t0.addingTimeInterval(hour))])
}

@Test func endedSnoozesAndForgottenPullRequestsArePruned() {
    var state = PersistedState()
    state.snooze([api1], for: .hour, now: t0)
    state.snooze([api2], for: .forever, now: t0)
    let nothingEnded = state.pruneSnoozes(now: t0, known: [api1, api2])
    #expect(!nothingEnded)
    // api1's hour is up, and api2 is no longer open nor in the history.
    let pruned = state.pruneSnoozes(now: t0.addingTimeInterval(hour), known: [api1])
    #expect(pruned)
    #expect(state.snoozes.isEmpty)
}

@Test func snoozesAreSavedAndOldStateStillLoads() throws {
    var state = PersistedState()
    state.snooze([api1], for: .day, now: t0)
    state.snooze([api2], for: .forever, now: t0)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let decoded = try JSONDecoder.github.decode(PersistedState.self, from: encoder.encode(state))
    #expect(decoded.snoozes == state.snoozes)
    let old = try JSONDecoder.github.decode(PersistedState.self, from: Data(#"{ "history": [] }"#.utf8))
    #expect(old.snoozes.isEmpty)
}

@Test func aSnoozedPullRequestIsLeftOutOfTheMenu() throws {
    let comment = { (id: String, number: Int) in
        PREvent(
            id: id, kind: .comment, repo: "acme/api", number: number, prTitle: "A change",
            prURL: "https://github.com/acme/api/pull/\(number)", author: "alice",
            headline: "alice commented", snippet: "", url: "https://github.com/c/\(id)", date: now
        )
    }
    let open = OpenPullRequest(repo: "acme/api", number: 1, title: "A change", url: api1, createdAt: t0)
    let deploy = DeployWatch(
        repo: "acme/api", number: 2, title: "Shipped", prURL: api2, environment: "production",
        commit: "abc", commitDate: t0, mergedAt: t0, phase: .waiting, changedAt: t0
    )
    let groups = ActivityGroups.build(
        history: [comment("a", 1), comment("b", 2), comment("c", 3)], open: [open], deploys: [deploy],
        hiding: [api1, api2]
    )
    #expect(groups.map(\.label) == ["api#3"])
}
