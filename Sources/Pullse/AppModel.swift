import AppKit
import Observation
import PullseCore

@MainActor
@Observable
final class AppModel {
    private(set) var history: [PREvent] = []
    /// My open PRs as of the latest successful poll, and the org it polled. Not saved, so
    /// empty until the first poll after launch.
    private var polledOpenPRs: (org: String, prs: [OpenPullRequest])?
    private(set) var lastPoll: Date?
    private(set) var lastError: String?
    private(set) var isPolling = false
    /// Set when macOS won't show Pullse's notifications (turned off, never allowed, or no
    /// banners), in words for the user.
    private(set) var notificationProblem: String?

    /// Unread events the menu shows: a snoozed PR's wait until it's back.
    var unreadCount: Int {
        let snoozed = snoozedURLs
        return history.filter { $0.isUnread && !snoozed.contains($0.prURL) }.count
    }

    /// Pull requests snoozed or hidden from the menu, including any whose time is up
    /// (the next poll drops those); `snoozedURLs` is the ones still hidden.
    private(set) var snoozes: [Snooze] = []

    var snoozedURLs: Set<String> {
        Set(snoozes.filter { $0.isActive(at: Date()) }.map(\.prURL))
    }

    /// The pull requests of the stacks the menu shows collapsed to one row.
    private(set) var collapsedStacks: Set<String> = []

    /// The open PRs to show: none from another org (the org was just changed and not polled
    /// yet), none from muted repositories, and no drafts when they're ignored.
    var openPRs: [OpenPullRequest] {
        guard let polled = polledOpenPRs, polled.org == settings.current.organization else { return [] }
        return ActivityGroups.visible(polled.prs, settings: settings.current.detectorSettings)
    }

    var openPullRequests: Int { openPRs.count }

    /// Merged PRs whose deploy is followed, as the menu shows them: none when it's turned
    /// off, from another org or a muted repository, or cleared.
    var deploys: [DeployWatch] {
        let current = settings.current
        guard current.trackDeploys, let org = current.organization else { return [] }
        let detector = current.detectorSettings
        return trackedDeploys.filter {
            !$0.isCleared && $0.repo.lowercased().hasPrefix(org.lowercased() + "/")
                && !detector.isMuted(nameWithOwner: $0.repo)
        }
    }

    /// Something for "Clear" to remove.
    var canClear: Bool { !history.isEmpty || deploys.contains { $0.phase == .approved } }

    private(set) var trackedDeploys: [DeployWatch] = []
    /// Merged PRs found with no deploy to follow, so their repository isn't read again for
    /// them. In memory only: after a relaunch they're looked at once more.
    @ObservationIgnored private var decidedWithoutDeploy: Set<String> = []

    let settings: SettingsModel
    let updater: Updater
    let shortcut = GlobalShortcut()
    @ObservationIgnored let notifier = Notifier()
    @ObservationIgnored private let client: GitHubClient
    @ObservationIgnored private let store: StateStore
    @ObservationIgnored private var state: PersistedState
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// A poll was asked for while one was running; run another as soon as it ends.
    @ObservationIgnored private var pollAgain = false
    @ObservationIgnored private var activationObservers: [NSObjectProtocol] = []

    convenience init() {
        self.init(store: StateStore(), settings: SettingsModel())
    }

    init(store: StateStore, settings: SettingsModel) {
        self.store = store
        self.settings = settings
        let client = GitHubClient()
        self.client = client
        updater = Updater(settings: settings, client: client)
        state = store.load()
        history = state.history
        trackedDeploys = state.deploys
        snoozes = state.snoozes
        collapsedStacks = Set(state.collapsedStacks)
    }

    /// Demo GIFs only: show a finished poll without talking to GitHub.
    func showAsPolled(openPRs: [OpenPullRequest], deploys: [DeployWatch] = [], at date: Date) {
        polledOpenPRs = (settings.current.organization ?? "", Stacks.assign(openPRs))
        trackedDeploys = deploys
        lastPoll = date
        lastError = nil
    }

    func start() {
        notifier.activate()
        Task { await refreshNotificationStatus() }
        watchForNotificationSettingChanges()
        announceUpdateIfNew()
        restartLoop()
        updater.start()
        watchShortcut()
    }

    /// Registers the menu shortcut, and again whenever it changes, in Settings or by hand.
    private func watchShortcut() {
        withObservationTracking {
            shortcut.apply(settings.current.openMenuShortcut)
        } onChange: { [weak self] in
            Task { @MainActor in self?.watchShortcut() }
        }
    }

    /// Once per new version: "Pullse updated to x.y.z", after an update or a reinstall.
    private func announceUpdateIfNew() {
        let current = updater.version
        defer {
            if state.lastRunVersion != current {
                state.lastRunVersion = current
                save()
            }
        }
        guard let previous = state.lastRunVersion.flatMap(SemanticVersion.init),
              let now = SemanticVersion(current), now > previous,
              settings.current.notifyAfterUpdate
        else { return }
        let notes = updater.repository.map { "https://github.com/\($0)/releases/tag/v\(current)" }
        notifier.sendUpdated(to: current, notesURL: notes ?? "https://github.com")
    }

    /// Poll now and restart the timer (also picks up a changed interval).
    func restartLoop() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(for: .seconds(self?.settings.current.pollInterval ?? 60))
            }
        }
    }

    /// Poll now. If a poll is already running, another one follows it rather than the
    /// request being dropped, so a caller always gets data fetched after it asked.
    func poll() async {
        guard !isPolling else {
            pollAgain = true
            return
        }
        isPolling = true
        defer { isPolling = false }
        repeat {
            pollAgain = false
            // Unstructured, so restarting the loop (which cancels the task awaiting this)
            // doesn't cancel the request half way and surface a spurious error.
            await Task { await self.fetchAndNotify() }.value
        } while pollAgain
    }

    private func fetchAndNotify() async {
        await refreshNotificationStatus()
        settings.reloadIfChanged()
        if let problem = settings.error {
            lastError = problem
            return
        }
        guard let org = settings.current.organization else {
            lastError = "Choose the GitHub organization to watch in Settings…"
            return
        }
        let settings = settings.current.detectorSettings
        // On the very first poll everything is baselined anyway, so skip the mentions
        // query; afterwards look back a little past the previous poll.
        let mentionsSince = settings.mentions
            ? state.seen.lastPollAt.map { $0.addingTimeInterval(-10 * 60) }
            : nil

        do {
            async let deploySnapshot = fetchDeploys(org: org)
            let snapshot = try await client.snapshot(org: org, mentionsSince: mentionsSince)
            let previousPoll = state.seen.lastPollAt
            let now = Date()
            let (detected, seen) = EventDetector.detect(
                snapshot, state: state.seen, settings: settings, now: now
            )
            var events = detected
            state.seen = seen
            if let deploySnapshot = await deploySnapshot {
                events += followDeploys(deploySnapshot, org: org, settings: settings, lastPoll: previousPoll, now: now)
            }
            state.record(events)
            history = state.history
            // Snoozes that ended, or whose PR Pullse has nothing left about, go.
            let known = Set(snapshot.myPullRequests.map(\.url) + state.history.map(\.prURL) + state.deploys.map(\.prURL))
            if state.pruneSnoozes(now: now, known: known) { snoozes = state.snoozes }
            // A snoozed PR's events are kept for when it's back, but don't notify.
            let snoozed = state.snoozedURLs(at: now)
            events.removeAll { snoozed.contains($0.prURL) }
            // Stacks are found before muted repos and ignored drafts are hidden, so a PR
            // keeps its place in a stack when one below it isn't shown.
            let stacked = Stacks.assign(snapshot.myPullRequests.map(OpenPullRequest.init))
            polledOpenPRs = (org, stacked)
            if state.updateCollapsedStacks(open: stacked) { collapsedStacks = Set(state.collapsedStacks) }
            lastPoll = Date()
            lastError = nil
            save()
            if !events.isEmpty {
                notifier.post(events)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// The deploys to follow, read while the open PRs are. Nil when deploys aren't tracked
    /// or the fetch failed, which leaves the followed deploys as they were rather than
    /// failing the poll: deploys are extra.
    private func fetchDeploys(org: String) async -> DeploySnapshot? {
        guard settings.current.trackDeploys else { return nil }
        // An approved deploy is done; only ones still on their way need their repository.
        let following = Set(state.deploys.filter { $0.phase != .approved && !$0.isCleared }.map(\.repo))
        let settled = Set(state.deploys.map(\.prURL)).union(decidedWithoutDeploy)
        return try? await client.deploys(
            org: org, since: Date().addingTimeInterval(-DeployTracker.lookback), settled: settled, following: following
        )
    }

    /// Moves the followed deploys on, and returns what to notify about.
    private func followDeploys(
        _ snapshot: DeploySnapshot, org: String, settings: DetectorSettings, lastPoll: Date?, now: Date
    ) -> [PREvent] {
        let (watches, events) = DeployTracker.update(
            state.deploys, snapshot: snapshot, org: org, settings: settings, lastPoll: lastPoll, now: now
        )
        state.deploys = watches
        trackedDeploys = watches
        // A merge read once and not followed has nothing to wait for: its repository has no
        // gated environment, or it was out before Pullse looked.
        let followed = Set(watches.map(\.prURL))
        // Only once its runs have had time to start: a merge looked at in the seconds before
        // they do would be decided too early and never looked at again.
        let settledBefore = now.addingTimeInterval(-DeployTracker.noRunsLimit)
        for pr in snapshot.merged where snapshot.repositories[pr.repository.nameWithOwner] != nil
            && !followed.contains(pr.url) && (pr.mergedAt ?? .distantPast) < settledBefore {
            decidedWithoutDeploy.insert(pr.url)
        }
        return events
    }

    /// `--check`: one live fetch, print what the last 24 hours would have notified
    /// about (without notifying or touching saved state), then quit.
    func check() async {
        if let problem = settings.error {
            print("error: \(problem)")
            exit(1)
        }
        guard let org = settings.current.organization else {
            print("error: no organization set. Add \"org\" to \(settings.file.url.path) or set it in Settings….")
            exit(1)
        }
        do {
            let settings = settings.current.detectorSettings
            let dayAgo = Date().addingTimeInterval(-24 * 60 * 60)
            async let deploySnapshot = self.settings.current.trackDeploys
                ? client.deploys(org: org, since: dayAgo, settled: [], following: []) : nil
            let snapshot = try await client.snapshot(
                org: org, mentionsSince: settings.mentions ? dayAgo : nil
            )
            let (events, _) = EventDetector.detect(
                snapshot, state: SeenState(lastPollAt: dayAgo), settings: settings, now: Date()
            )
            print("Logged in as \(snapshot.login) · \(snapshot.myPullRequests.count) open PRs in \(org) · \(snapshot.mentionedPullRequests.count) PRs mentioning you")
            print("Notifications: \(await notifier.problem() ?? "allowed, with banners")")
            await updater.check()
            if let error = updater.error {
                print("Updates: \(error)")
            } else if let update = updater.available {
                print("Updates: \(update.version.description) is available (\(update.pageURL))")
            } else {
                print("Updates: \(updater.version) is up to date (\(updater.repository ?? "no update source"))")
            }
            if let local = updater.localBuildDescription {
                print("Build: \(local)")
            }
            print("Install: " + (updater.canInstallInPlace ? "in place"
                : updater.hasPlaceholderBundleID ? "download only, built without a bundle id"
                : "download only, not in an Applications folder"))
            print("Open PRs:")
            let open = Stacks.assign(snapshot.myPullRequests.map(OpenPullRequest.init))
            for pr in ActivityGroups.visible(open, settings: settings) {
                let status = [
                    pr.ci.map { "CI \($0)" }, pr.isDraft ? "draft" : pr.review.map { "review \($0)" },
                    pr.stack.map { "stack \($0.depth)/\($0.height) (\($0.description))" },
                    pr.inMergeQueue ? "in the merge queue" : nil,
                    pr.unresolvedThreads > 0 ? "\(pr.unresolvedThreads) unresolved" : nil,
                ].compactMap { $0 }
                print("  \(pr.prLabel)  \(pr.title.prefix(50))  \(status.isEmpty ? "-" : status.joined(separator: ", "))")
            }
            if let snapshot = try await deploySnapshot {
                let (watches, _) = DeployTracker.update(
                    [], snapshot: snapshot, org: org, settings: settings, lastPoll: dayAgo, now: Date()
                )
                let gated = snapshot.repositories.keys.sorted().map { repo in
                    let envs = snapshot.repositories[repo]!.gatedEnvironments(
                        override: settings.deployEnvironments(for: repo)
                    )
                    return "\(repo.split(separator: "/").last ?? "") \(envs.isEmpty ? "-" : envs.joined(separator: ", "))"
                }
                print("Deploys needing approval (\(gated.isEmpty ? "no merged PRs" : gated.joined(separator: "; "))):")
                for watch in watches where !settings.isMuted(nameWithOwner: watch.repo) {
                    print("  \(watch.prLabel)  \(watch.title.prefix(50))  \(watch.summary)")
                }
            }
            print("\(events.count) events in the last 24h:")
            for event in events {
                print("  \(event.date.formatted(date: .omitted, time: .shortened))  \(event.prLabel)  \(event.headline)  \(event.snippet.prefix(60))")
            }
            exit(0)
        } catch {
            print("error: \(error.localizedDescription)")
            exit(1)
        }
    }

    func markAllRead() {
        guard unreadCount > 0 else { return }
        // A snoozed PR's events stay unread, for when it's back.
        let snoozed = snoozedURLs
        for index in state.history.indices where !snoozed.contains(state.history[index].prURL) {
            state.history[index].isUnread = false
        }
        history = state.history
        save()
    }

    /// The permission can change in System Settings at any time. Re-read it whenever Pullse
    /// is brought forward (opening the menu or Settings does that), rather than relying on
    /// the menu's onAppear, which a menu bar popover doesn't reliably fire on every open.
    private func watchForNotificationSettingChanges() {
        let names = [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification]
        activationObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refreshNotificationStatus() }
            }
        }
    }

    func refreshNotificationStatus() async {
        notificationProblem = await notifier.problem()
    }

    /// "Send test notification": posts one and adds the same item to the activity list,
    /// linking to the repository Pullse was built from.
    func sendTest() async {
        await notifier.requestPermissionIfNeeded()
        await refreshNotificationStatus()
        let link = updater.repository.map { "https://github.com/\($0)" } ?? "https://github.com"
        let event = PREvent(
            id: "test-\(UUID().uuidString)", kind: .test, repo: "Pullse", number: 0,
            prTitle: "Test notification", prURL: "pullse:test", author: nil,
            headline: "Test notification",
            snippet: notificationProblem.map { "Added here, but not shown by macOS: \($0)" }
                ?? "Notifications work. Click to open the Pullse repository.",
            url: link, date: Date()
        )
        state.record([event])
        history = state.history
        save()
        notifier.sendTest(event)
    }

    /// Clears the activity, and the deploys that are approved; the ones still on their way
    /// stay until they're out.
    func clearHistory() {
        state.history = []
        history = []
        for index in state.deploys.indices where state.deploys[index].phase == .approved {
            state.deploys[index].isCleared = true
        }
        trackedDeploys = state.deploys
        save()
    }

    /// Hides these pull requests from the menu, and their notifications, for the time set
    /// in Settings.
    func snooze(_ urls: [String]) {
        state.snooze(urls, for: settings.current.snoozeDuration, now: Date())
        snoozes = state.snoozes
        save()
    }

    /// Shows a stack in the menu as one row, or as its pull requests again.
    func setStack(_ urls: [String], collapsed: Bool) {
        state.setStack(urls, collapsed: collapsed, open: polledOpenPRs?.prs ?? [])
        collapsedStacks = Set(state.collapsedStacks)
        save()
    }

    /// Brings every snoozed and hidden pull request back.
    func resetSnoozes() {
        state.snoozes = []
        snoozes = []
        save()
    }

    func open(_ event: PREvent) {
        if let index = state.history.firstIndex(where: { $0.id == event.id }) {
            state.history[index].isUnread = false
            history = state.history
            save()
        }
        // History may predate the link check, so check again right before opening.
        if let link = GitHubLink.safe(event.url, fallback: event.prURL), let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        }
    }

    /// A group heading in the menu.
    func open(_ group: ActivityGroups.Group) {
        if let link = group.link, let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        }
    }

    private func save() {
        do {
            try store.save(state)
        } catch {
            lastError = "Couldn't save state: \(error.localizedDescription)"
        }
    }
}
