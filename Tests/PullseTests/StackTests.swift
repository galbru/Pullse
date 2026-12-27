import Foundation
import Testing
@testable import PullseCore

private func open(_ fields: [[String: Any]]) throws -> [OpenPullRequest] {
    Stacks.assign(try snapshot(mine: fields).myPullRequests.map(OpenPullRequest.init))
}

private func stacks(_ prs: [OpenPullRequest]) -> [String: StackPosition] {
    Dictionary(uniqueKeysWithValues: prs.compactMap { pr in pr.stack.map { (pr.prLabel, $0) } })
}

// MARK: - Finding stacks

@Test func aChainOfBranchesIsAStackNumberedFromTheBottom() throws {
    let prs = try open([
        pr(number: 3, base: "branch-2"),
        pr(number: 1, base: "main"),
        pr(number: 2, base: "branch-1"),
    ])
    let stack = stacks(prs)
    #expect(prs.map(\.number) == [3, 1, 2])  // the order given
    #expect(stack["api#1"]?.depth == 1)
    #expect(stack["api#2"]?.depth == 2)
    #expect(stack["api#3"]?.depth == 3)
    #expect(Set(stack.values.map(\.height)) == [3])
    #expect(Set(stack.values.map(\.bottom)) == ["https://github.com/acme/api/pull/1"])
    #expect(stack["api#1"]?.description == "Bottom of the stack · below api#2")
    #expect(stack["api#2"]?.description == "On top of api#1 · below api#3")
    #expect(stack["api#3"]?.description == "On top of api#2")
}

@Test func aPullRequestOnNoneOfMyBranchesIsNotInAStack() throws {
    let prs = try open([pr(number: 1), pr(number: 2, base: "someone-elses-branch")])
    #expect(prs.allSatisfy { $0.stack == nil })
}

@Test func branchesOnlyStackWithinOneRepository() throws {
    let prs = try open([
        pr(repo: "acme/api", number: 1, head: "feature"),
        pr(repo: "acme/web", number: 2, base: "feature"),
    ])
    #expect(prs.allSatisfy { $0.stack == nil })
}

@Test func aBranchInAForkSaysNothingAboutTheBaseRepository() throws {
    let prs = try open([
        pr(number: 1, head: "feature", fromFork: true),
        pr(number: 2, base: "feature"),
    ])
    #expect(prs.allSatisfy { $0.stack == nil })
}

@Test func twoPullRequestsOnTheSameOneShareADepth() throws {
    let stack = stacks(try open([
        pr(number: 1),
        pr(number: 3, base: "branch-1"),
        pr(number: 2, base: "branch-1"),
    ]))
    #expect(stack["api#2"]?.depth == 2)
    #expect(stack["api#3"]?.depth == 2)
    #expect(stack["api#3"]?.height == 2)
    #expect(stack["api#1"]?.above == ["api#2", "api#3"])
}

@Test func pullRequestsBasedOnEachOtherHaveNoBottomAndNoStack() throws {
    let prs = try open([
        pr(number: 1, base: "branch-2"),
        pr(number: 2, base: "branch-1"),
    ])
    #expect(prs.allSatisfy { $0.stack == nil })
}

@Test func mentionedPullRequestsDecodeWithoutTheBranchFields() throws {
    let fields = pr(author: actor("alice"))
        .filter { !["baseRefName", "headRefName", "isCrossRepository"].contains($0.key) }
    let mentioned = try #require(try snapshot(mentioned: [fields]).mentionedPullRequests.first)
    #expect(mentioned.baseRefName == nil)
    #expect(OpenPullRequest(mentioned).headRef == nil)
}

// MARK: - Listing them

@Test func aStacksQuietPullRequestsStayTogetherBottomFirst() throws {
    let day: TimeInterval = 86_400
    let prs = try open([
        pr(number: 1, createdAt: t0.addingTimeInterval(-9 * day)),
        pr(number: 2, createdAt: t0.addingTimeInterval(-1 * day), base: "branch-1"),
        pr(number: 3, createdAt: t0.addingTimeInterval(-8 * day), base: "branch-2"),
        pr(number: 7, createdAt: t0.addingTimeInterval(-3 * day)),
        pr(number: 8, createdAt: t0.addingTimeInterval(-0.5 * day)),
    ])
    let groups = ActivityGroups.build(history: [], open: prs)
    // The stack goes where its newest PR (#2) would: after #8, before #7.
    #expect(groups.map(\.label) == ["api#8", "api#1", "api#2", "api#3", "api#7"])
    #expect(groups.map(\.stackedWithPrevious) == [false, false, true, true, false])
    #expect(groups.map(\.stackedWithNext) == [false, true, true, false, false])
}

@Test func aStackWithActivityMovesUpTogether() throws {
    let prs = try open([
        pr(number: 1), pr(number: 2, base: "branch-1"), pr(number: 3, base: "branch-2"), pr(number: 9),
    ])
    func comment(_ id: String, on number: Int, at date: Date) -> PREvent {
        PREvent(
            id: id, kind: .comment, repo: "acme/api", number: number, prTitle: "A change",
            prURL: "https://github.com/acme/api/pull/\(number)", author: "alice",
            headline: "alice commented", snippet: "", url: "https://github.com/c/\(id)", date: date
        )
    }
    let mention = PREvent(
        id: "m", kind: .mention, repo: "acme/docs", number: 4, prTitle: "Docs",
        prURL: "https://github.com/acme/docs/pull/4", author: "bob",
        headline: "bob mentioned you", snippet: "", url: "https://github.com/c/m", date: now
    )
    // Newest first: the mention, then #3's comment, then #1's, then #9's.
    let history = [mention, comment("c", on: 3, at: t0), comment("a", on: 1, at: t0), comment("n", on: 9, at: t0)]
    let groups = ActivityGroups.build(history: history, open: prs)
    #expect(groups.map(\.label) == ["docs#4", "api#1", "api#2", "api#3", "api#9"])
    #expect(groups.map(\.events.count) == [1, 1, 0, 1, 1])
    #expect(groups.map(\.stackedWithPrevious) == [false, false, true, true, false])
    #expect(groups.map(\.stackedWithNext) == [false, true, true, false, false])
}

@Test(arguments: [
    // By name the stack goes where its bottom PR (#1) would.
    (ActivitySort.name, ["api#1", "api#2", "api#3", "api#7", "api#8"]),
    // By creation it goes where its newest PR (#2) would: after #8, before #7, though
    // #7 has the newest activity.
    (.created, ["api#8", "api#1", "api#2", "api#3", "api#7"]),
    (.activity, ["api#7", "api#8", "api#1", "api#2", "api#3"]),
])
func aStackStaysTogetherInEveryOrder(sort: ActivitySort, expected: [String]) throws {
    let day: TimeInterval = 86_400
    let prs = try open([
        pr(number: 1, createdAt: t0.addingTimeInterval(-9 * day)),
        pr(number: 2, createdAt: t0.addingTimeInterval(-1 * day), base: "branch-1"),
        pr(number: 3, createdAt: t0.addingTimeInterval(-8 * day), base: "branch-2"),
        pr(number: 7, createdAt: t0.addingTimeInterval(-3 * day)),
        pr(number: 8, createdAt: t0.addingTimeInterval(-0.5 * day)),
    ])
    let comment = PREvent(
        id: "c", kind: .comment, repo: "acme/api", number: 7, prTitle: "A change",
        prURL: "https://github.com/acme/api/pull/7", author: "alice",
        headline: "alice commented", snippet: "", url: "https://github.com/c/c", date: now
    )
    let groups = ActivityGroups.build(history: [comment], open: prs, sort: sort)
    #expect(groups.map(\.label) == expected)
    let stacked = groups.map(\.stackedWithPrevious)
    #expect(stacked.filter { $0 }.count == 2)
}

// MARK: - Snoozing

@Test func aSnoozedPullRequestLeavesTheRestOfItsStackTogether() throws {
    let prs = try open([
        pr(number: 1),
        pr(number: 2, base: "branch-1"),
        pr(number: 3, base: "branch-2"),
        pr(number: 7),
    ])
    let groups = ActivityGroups.build(
        history: [], open: prs, sort: .name, hiding: ["https://github.com/acme/api/pull/2"]
    )
    #expect(groups.map(\.label) == ["api#1", "api#3", "api#7"])
    #expect(groups.map(\.stackedWithNext) == [true, false, false])
}

// MARK: - Collapsing

private func url(_ number: Int) -> String { "https://github.com/acme/api/pull/\(number)" }

@Test func aCollapsedStackIsOneGroupAtItsPlace() throws {
    let prs = try open([
        pr(number: 1), pr(number: 2, base: "branch-1"), pr(number: 3, base: "branch-2"), pr(number: 7),
    ])
    let comment = PREvent(
        id: "c", kind: .comment, repo: "acme/api", number: 3, prTitle: "A change",
        prURL: url(3), author: "alice", headline: "alice commented", snippet: "",
        url: "https://github.com/c/c", date: now
    )
    let groups = ActivityGroups.build(history: [comment], open: prs, sort: .name, collapsed: [url(2)])
    #expect(groups.map(\.label) == ["api#1", "api#7"])
    #expect(groups[0].folded.map(\.label) == ["api#2", "api#3"])
    #expect(groups[0].members.flatMap(\.events).map(\.id) == ["c"])
    #expect(groups.map(\.stackedWithNext) == [false, false])
    // One row for the keyboard, without the folded PR's event.
    #expect(ActivityGroups.rowIDs(groups) == ["group:" + url(1), "group:" + url(7)])
}

@Test func aCollapsedStackDownToOnePullRequestIsListedAsUsual() throws {
    let prs = try open([pr(number: 1), pr(number: 2, base: "branch-1")])
    let groups = ActivityGroups.build(
        history: [], open: prs, hiding: [url(2)], collapsed: [url(1), url(2)]
    )
    #expect(groups.map(\.label) == ["api#1"])
    #expect(groups[0].folded.isEmpty)
}

@Test func collapsingAndExpandingAStack() {
    var state = PersistedState()
    state.setStack([url(2), url(1)], collapsed: true)
    #expect(state.collapsedStacks == [url(1), url(2)])
    state.setStack([url(1), url(2)], collapsed: false)
    #expect(state.collapsedStacks.isEmpty)
}

@Test func aCollapsedStackKeepsUpWithItsPullRequests() throws {
    var state = PersistedState()
    state.collapsedStacks = [url(1), url(2), url(9)]
    // #1 merged, #3 opened on top of #2, and #9 (in no stack now) is forgotten.
    let prs = try open([pr(number: 2), pr(number: 3, base: "branch-2"), pr(number: 9)])
    let changed = state.updateCollapsedStacks(open: prs)
    #expect(changed)
    #expect(state.collapsedStacks == [url(2), url(3)])
    let again = state.updateCollapsedStacks(open: prs)
    #expect(!again)
}

@Test func collapsedStacksAreSaved() throws {
    var state = PersistedState()
    state.collapsedStacks = [url(1)]
    let data = try JSONEncoder().encode(state)
    #expect(try JSONDecoder().decode(PersistedState.self, from: data).collapsedStacks == [url(1)])
    // A state file from before collapsing existed still loads.
    #expect(try JSONDecoder().decode(PersistedState.self, from: Data("{}".utf8)).collapsedStacks.isEmpty)
}

@Test func expandingAStackTakesItsUnlistedPullRequestsToo() throws {
    // #3 is a draft the menu leaves out; it was collapsed with the rest.
    let prs = try open([pr(number: 1), pr(number: 2, base: "branch-1"), pr(number: 3, base: "branch-2"), pr(number: 7)])
    var state = PersistedState()
    state.collapsedStacks = [url(1), url(2), url(3)]
    state.setStack([url(1), url(2)], collapsed: false, open: prs)
    #expect(state.collapsedStacks.isEmpty)
    // So the next poll doesn't collapse it again.
    let changed = state.updateCollapsedStacks(open: prs)
    #expect(!changed)
    #expect(state.collapsedStacks.isEmpty)
}
