import Foundation

// Decodable shapes for the GraphQL responses in Queries.swift. Only the fields the
// detector reads are modelled; everything is optional where GitHub may return null.

public struct Actor: Decodable, Sendable, Hashable {
    public let login: String
    public let typename: String?

    enum CodingKeys: String, CodingKey {
        case login
        case typename = "__typename"
    }

    public var isBot: Bool {
        typename == "Bot" || login.hasSuffix("[bot]")
    }
}

/// A GraphQL connection; `nodes` entries can be null when the viewer lacks access.
public struct Connection<Node: Decodable & Sendable>: Decodable, Sendable {
    public let nodes: [Node?]?

    public var items: [Node] { (nodes ?? []).compactMap { $0 } }
}

/// An issue comment or an inline review comment — both carry the same fields.
public struct Comment: Decodable, Sendable {
    public let id: String
    public let body: String?
    public let url: String
    public let createdAt: Date
    /// Inline review comments only: when the review holding it was submitted. A draft
    /// comment's `createdAt` is when it was written, which can be long before anyone
    /// could see it.
    public var publishedAt: Date? = nil
    public let author: Actor?

    /// When the comment became visible.
    public var date: Date { publishedAt ?? createdAt }
}

public struct Review: Decodable, Sendable {
    public let id: String
    public let state: String
    public let body: String?
    public let url: String
    public let submittedAt: Date?
    public let author: Actor?
    /// Its inline comments, including replies to older threads (each reply is a
    /// review of its own). Not requested in every query.
    public let comments: Connection<Comment>?
}

/// One entry of a commit's status check rollup: either a CheckRun (GitHub Actions and
/// other apps) or a legacy commit StatusContext.
public struct CheckContext: Decodable, Sendable {
    public let typename: String
    public let id: String
    // CheckRun
    public let name: String?
    public let status: String?
    public let conclusion: String?
    public let completedAt: Date?
    public let detailsUrl: String?
    /// Grows with every check run GitHub creates, so the larger of two is the newer.
    public var databaseId: Int? = nil
    /// The workflow it belongs to, for an Actions check run. Not requested in every query.
    public var checkSuite: CheckSuiteRef? = nil
    // StatusContext
    public let context: String?
    public let state: String?
    public let targetUrl: String?
    public let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case typename = "__typename"
        case id, name, status, conclusion, completedAt, detailsUrl, databaseId, checkSuite
        case context, state, targetUrl, createdAt
    }

    public var displayName: String { name ?? context ?? "check" }

    /// The outcome in CheckRun vocabulary, or nil while the check is still running.
    public var outcome: String? {
        if typename == "StatusContext" {
            switch state {
            case "SUCCESS": return "SUCCESS"
            case "FAILURE", "ERROR": return "FAILURE"
            default: return nil
            }
        }
        return status == "COMPLETED" ? conclusion : nil
    }

    public var finishedAt: Date? { completedAt ?? createdAt }

    /// The same job of the same workflow: a newer run with this key replaces an older one,
    /// as when a re-run, or a new run that cancels the one in progress, starts. Nil for
    /// anything but an Actions check run.
    var rerunKey: String? {
        guard let workflow = checkSuite?.workflowRun?.workflow?.id, let name else { return nil }
        return workflow + "\n" + name
    }
    /// The check's own page, only when it is on GitHub: `detailsUrl` and `targetUrl` are
    /// set by whoever reports the check (see `GitHubLink`). Nil makes the event link to
    /// the PR's checks page instead.
    public var link: String? { GitHubLink.safe(detailsUrl ?? targetUrl) }
}

public struct CheckSuiteRef: Decodable, Sendable {
    public struct WorkflowRun: Decodable, Sendable {
        public struct Workflow: Decodable, Sendable { public let id: String }
        public let workflow: Workflow?
    }
    public let workflowRun: WorkflowRun?
}

public struct StatusCheckRollup: Decodable, Sendable {
    /// The head commit's combined result: SUCCESS, FAILURE, ERROR, PENDING or EXPECTED.
    /// Only requested for my own PRs.
    public var state: String? = nil
    public let contexts: Connection<CheckContext>

    /// How many contexts the query asks for; with this many, some may be missing.
    static let contextsLimit = 100

    /// `state`, except that a failure only from check runs a newer run of the same
    /// workflow job has replaced doesn't count. GitHub's rollup still counts those (a run
    /// cancelled by a newer one, or a failed run that a re-run fixed) while the pull
    /// request page shows only the newest, so the menu said failing when the page said
    /// passed. When every context isn't at hand, the rollup stands.
    public var currentState: String? {
        guard state == "FAILURE" || state == "ERROR" else { return state }
        let checks = contexts.items
        guard checks.count < Self.contextsLimit else { return state }
        var newest: [String: CheckContext] = [:]
        for check in checks {
            guard let key = check.rerunKey else { continue }
            if let other = newest[key], (other.databaseId ?? 0) >= (check.databaseId ?? 0) { continue }
            newest[key] = check
        }
        let current = checks.filter { check in
            check.rerunKey.map { newest[$0]?.id == check.id } ?? true
        }
        guard current.count < checks.count else { return state }
        let fine: Set<String> = ["SUCCESS", "SKIPPED", "NEUTRAL"]
        if current.contains(where: { $0.outcome.map { !fine.contains($0) } ?? false }) { return state }
        return current.contains { $0.outcome == nil } ? "PENDING" : "SUCCESS"
    }
}

public struct Commit: Decodable, Sendable {
    public let statusCheckRollup: StatusCheckRollup?
}

public struct CommitNode: Decodable, Sendable {
    public let commit: Commit
}

public struct Repository: Decodable, Sendable {
    public let nameWithOwner: String

    public var name: String {
        nameWithOwner.split(separator: "/").last.map(String.init) ?? nameWithOwner
    }
}

/// A review conversation: an inline comment and its replies, which someone resolves once
/// it's dealt with.
public struct ReviewThread: Decodable, Sendable {
    public let isResolved: Bool
}

public struct PullRequest: Decodable, Sendable {
    public let id: String
    public let number: Int
    public let title: String
    public let url: String
    public let body: String?
    public let createdAt: Date
    public let author: Actor?
    public let repository: Repository
    public let comments: Connection<Comment>
    public let reviews: Connection<Review>
    /// Only requested for my own PRs (CI results, merge state); absent in the
    /// mentions query, which is why these are all optional.
    public let commits: Connection<CommitNode>?
    /// Only requested for my own PRs, for the open-PR list in the menu.
    public var isDraft: Bool? = nil
    /// APPROVED, CHANGES_REQUESTED or REVIEW_REQUIRED; null when no review is required.
    public var reviewDecision: String? = nil
    /// MERGEABLE, CONFLICTING, or UNKNOWN while GitHub is still working it out.
    public var mergeable: String? = nil
    /// The branch it merges into and the branch it brings, for finding stacks: a PR whose
    /// base is another of my PRs' head sits on top of it. Only requested for my own PRs.
    public var baseRefName: String? = nil
    public var headRefName: String? = nil
    /// True when the head branch is in a fork, where its name says nothing about the
    /// base repository's branches.
    public var isCrossRepository: Bool? = nil
    /// True while it waits in the base branch's merge queue. Only requested for my own PRs.
    public var isInMergeQueue: Bool? = nil
    /// Its review conversations, for counting the unresolved ones. Only requested for my
    /// own PRs.
    public var reviewThreads: Connection<ReviewThread>? = nil

    public var checks: [CheckContext] {
        commits?.items.last?.commit.statusCheckRollup?.contexts.items ?? []
    }

    /// Inline comments, read through the reviews rather than the review threads:
    /// threads come back in creation order, so on a busy PR a new reply in an old
    /// thread would fall outside the page, while its review is always among the latest.
    public var reviewComments: [Comment] {
        reviews.items.flatMap { $0.comments?.items ?? [] }
    }
}

/// A search result node, or one looked up by id. Either can in principle be something
/// other than a PR (as `{}`), so a node that doesn't decode as a PullRequest is dropped
/// rather than failing the poll.
struct SearchNode: Decodable, Sendable {
    let pullRequest: PullRequest?

    init(from decoder: Decoder) throws {
        pullRequest = try? PullRequest(from: decoder)
    }
}

struct SearchResult: Decodable, Sendable {
    let nodes: [SearchNode?]

    var pullRequests: [PullRequest] { nodes.compactMap { $0?.pullRequest } }
}

struct PageInfo: Decodable, Sendable {
    let hasNextPage: Bool
    let endCursor: String?
}

/// One page of `Queries.myOpenPullRequestIDs`.
struct MyOpenPullRequestIDsData: Decodable, Sendable {
    struct Owner: Decodable, Sendable { let login: String }
    struct Repository: Decodable, Sendable { let owner: Owner }
    struct Node: Decodable, Sendable {
        let id: String
        let repository: Repository
    }
    struct Page: Decodable, Sendable {
        let pageInfo: PageInfo
        let nodes: [Node?]
    }
    struct Viewer: Decodable, Sendable {
        let login: String
        let pullRequests: Page
    }

    let viewer: Viewer
}

/// `Queries.myPullRequests`: the PRs asked for by id, in that order. An id that no longer
/// resolves (the PR was deleted since it was listed) comes back null and is dropped.
struct MyPullRequestsData: Decodable, Sendable {
    let nodes: [SearchNode?]

    var pullRequests: [PullRequest] { nodes.compactMap { $0?.pullRequest } }
}

/// One page of `Queries.myMergedPullRequests`.
struct MyMergedPullRequestsData: Decodable, Sendable {
    struct Page: Decodable, Sendable { let nodes: [MergedPullRequest?] }
    struct Viewer: Decodable, Sendable { let pullRequests: Page }
    let viewer: Viewer
}

struct RepositoryDeploymentsData: Decodable, Sendable {
    let repository: RepositoryDeployments?
}

struct MentionsData: Decodable, Sendable {
    let search: SearchResult
}

/// Something worth telling the user about.
public struct PREvent: Codable, Sendable, Identifiable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case comment, review, ci, mention
        /// A state the pull request entered rather than an item someone created.
        case condition
        /// A merged pull request's deploy waiting for approval, or approved.
        case deploy
        /// Made by "Send test notification"; not from GitHub activity.
        case test
    }

    public let id: String
    public let kind: Kind
    public let repo: String
    public let number: Int
    public let prTitle: String
    public let prURL: String
    /// When the pull request was opened, for ordering the menu by it. Nil for events
    /// saved before it was recorded, and for the test notification.
    public let prCreatedAt: Date?
    public let author: String?
    /// "alice commented", "approved", "CI failed: lint, test"
    public let headline: String
    public let snippet: String
    public let url: String
    public let date: Date
    /// Which condition fired, for `.condition` events: the menu reads its rule for an
    /// icon and a tint.
    public let condition: PRCondition?
    /// Failed / changes requested — rendered in red.
    public let isNegative: Bool
    public var isUnread: Bool

    public init(
        id: String, kind: Kind, repo: String, number: Int, prTitle: String, prURL: String,
        author: String?, headline: String, snippet: String, url: String, date: Date,
        condition: PRCondition? = nil, isNegative: Bool = false, isUnread: Bool = true,
        prCreatedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.repo = repo
        self.number = number
        self.prTitle = prTitle
        self.prURL = prURL
        self.prCreatedAt = prCreatedAt
        self.author = author
        self.headline = headline
        self.snippet = snippet
        self.url = url
        self.date = date
        self.condition = condition
        self.isNegative = isNegative
        self.isUnread = isUnread
    }

    /// Set when a newer event of the same kind replaces this one rather than adding to
    /// it: a condition that fires again on the same pull request. History keeps one
    /// event per key, and the notification uses it as its id so macOS replaces the
    /// earlier one too.
    public var replacementKey: String? {
        if kind == .deploy, let phase = id.lastIndex(of: ":") {
            return String(id[..<phase])  // one per environment and pull request
        }
        guard kind == .condition, let condition else { return nil }
        return "\(condition.rawValue):\(prURL)"
    }

    /// "api#1964"
    public var prLabel: String {
        kind == .test ? "Pullse" : Self.label(repo: repo, number: number)
    }

    /// "acme/api", 1964 → "api#1964"
    public static func label(repo: String, number: Int) -> String {
        let name = repo.split(separator: "/").last.map(String.init) ?? repo
        return "\(name)#\(number)"
    }
}
