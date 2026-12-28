import PullseCore
import SwiftUI

struct MenuView: View {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings
    /// Height of the event list's content. A ScrollView with a max height grows to that
    /// max, so the list is sized to its content (up to `maxListHeight`) by measuring it.
    /// Plain `State`, see EventRow.
    private let listHeight = State<CGFloat>(initialValue: 0)
    private let maxListHeight: CGFloat = 440
    /// Height of the whole menu, for `FitWindowToContent`. Plain `State`, see EventRow.
    private let contentHeight = State<CGFloat>(initialValue: 0)
    /// The highlighted row (`ActivityGroups.headingID`/`eventID`), from the keyboard or
    /// the pointer. Plain `State`, see EventRow.
    private let selection = State<String?>(initialValue: nil)
    /// Set when the keyboard moved the selection, so the list scrolls to it; the pointer
    /// moving over a row shouldn't scroll.
    private let scrollToSelection = State(initialValue: false)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let groups = activityGroups()
            header
            Divider()
            if let problem = model.notificationProblem {
                NotificationsOffBanner(problem: problem) { model.notifier.openSystemSettings() }
                Divider()
            }
            if model.updater.available != nil {
                UpdateBanner(updater: model.updater)
                Divider()
            }
            if groups.isEmpty {
                empty
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        // Not a LazyVStack: it kept a row's old right-click menu after the
                        // row changed, so a collapsed stack still offered "Collapse" and
                        // never "Expand". The list is at most 100 events. Unlike a lazy
                        // stack it is as wide as its widest row, and the ScrollView and the
                        // menu follow it, so a row must never be wider than the menu: chips
                        // wrap (`ChipFlow`) rather than run off the edge.
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(groups) { group in
                                let heading = ActivityGroups.headingID(group)
                                if !group.folded.isEmpty {
                                    StackSummary(group: group, isSelected: selection.wrappedValue == heading) {
                                        hover(heading, $0)
                                    } action: {
                                        model.setStack(group.members.map(\.prURL), collapsed: false)
                                    }
                                    .id(heading)
                                    .contextMenu { groupMenu(group, in: groups) }
                                } else {
                                    GroupHeader(group: group, isSelected: selection.wrappedValue == heading) {
                                        hover(heading, $0)
                                    } action: {
                                        model.open(group)
                                    }
                                    .id(heading)
                                    .contextMenu { groupMenu(group, in: groups) }
                                    .background(DeployTint.color(group.deployPhase))
                                    .modifier(StackLine(
                                        group: group, joinsAbove: group.stackedWithPrevious, joinsBelow: true, inset: 10
                                    ))
                                    if group.events.isEmpty {
                                        Text(group.deploys.first?.summary ?? "No new activity")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                            .padding(.leading, 36)
                                            .padding(.vertical, 4)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .contentShape(Rectangle())
                                            .contextMenu { groupMenu(group, in: groups) }
                                            .background(DeployTint.color(group.deployPhase))
                                            .modifier(StackLine(
                                                group: group, joinsAbove: true, joinsBelow: group.stackedWithNext, inset: 4
                                            ))
                                    }
                                    ForEach(group.events) { event in
                                        let row = ActivityGroups.eventID(event)
                                        EventRow(event: event, isSelected: selection.wrappedValue == row) {
                                            hover(row, $0)
                                        } action: {
                                            model.open(event)
                                        }
                                        .id(row)
                                        .contextMenu { groupMenu(group, in: groups) }
                                        .background(DeployTint.color(group.deployPhase))
                                        .modifier(StackLine(
                                            group: group, joinsAbove: true,
                                            joinsBelow: event.id != group.events.last?.id || group.stackedWithNext, inset: 4
                                        ))
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: ListHeightKey.self, value: proxy.size.height)
                        })
                    }
                    .frame(height: min(max(listHeight.wrappedValue, 1), maxListHeight))
                    // No scroll bar while everything fits.
                    .scrollIndicators(listHeight.wrappedValue > maxListHeight ? .automatic : .never)
                    .onPreferenceChange(ListHeightKey.self) { listHeight.wrappedValue = $0 }
                    .onChange(of: selection.wrappedValue) { _, row in
                        guard scrollToSelection.wrappedValue, let row else { return }
                        scrollToSelection.wrappedValue = false
                        scroller.scrollTo(row)
                    }
                }
            }
            Divider()
            footer
        }
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { proxy in
            Color.clear.preference(key: MenuHeightKey.self, value: proxy.size.height)
        })
        .onPreferenceChange(MenuHeightKey.self) { contentHeight.wrappedValue = $0 }
        .background(FitWindowToContent(height: contentHeight.wrappedValue))
        .background(MenuKeys(onOpen: { selection.wrappedValue = nil }) { key in
            handle(key, rows: ActivityGroups.rowIDs(activityGroups()))
        })
        // Catches notifications being turned on in System Settings since the last look.
        .onAppear { Task { await model.refreshNotificationStatus() } }
        // Whatever was unread has now been seen; the highlight stays until the popover closes.
        .onDisappear { model.markAllRead() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Pull request activity").font(.headline)
                status
            }
            Spacer()
            if model.isPolling {
                ProgressView().controlSize(.small)
            } else {
                Button {
                    Task { await model.poll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh now (⌘R)")
            }
        }
        .padding(12)
    }

    @ViewBuilder private var status: some View {
        if let error = model.lastError {
            Text(error)
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        } else if let lastPoll = model.lastPoll {
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                Text("\(model.openPullRequests) open PRs in \(model.settings.current.org) · checked \(lastPoll.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("Checking GitHub…").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray").font(.title2).foregroundStyle(.secondary)
            Text("Nothing yet").font(.callout)
            Text("New comments, reviews, CI results and mentions will show up here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }

    private var footer: some View {
        HStack {
            Button("Mark all read") { model.markAllRead() }
                .disabled(model.unreadCount == 0)
            Button("Clear") { model.clearHistory() }
                .disabled(!model.canClear)
                .help("Remove everything from this list, except deploys still waiting to go out")
            Spacer()
            Text("v\(model.updater.version)")
                .font(.caption)
                .foregroundStyle(.tertiary)
            if let local = model.updater.localBuildDescription {
                Label("local", systemImage: "hammer")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .help("Built on this Mac (\(local)), not a release")
            }
            Spacer()
            Button("Settings…") { showSettings() }
                .help("Settings (⌘S)")
            Button("Quit") { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(10)
    }

    /// The pointer highlights the row it is over, and clears it on the way out.
    private func hover(_ row: String, _ inside: Bool) {
        if inside {
            selection.wrappedValue = row
        } else if selection.wrappedValue == row {
            selection.wrappedValue = nil
        }
    }

    /// The menu's keys. Returns false for keys it leaves to the window.
    private func handle(_ key: MenuKeys.Key, rows: [String]) -> Bool {
        switch (key.code, key.command) {
        case (125, false), (126, false):  // ↓ ↑
            scrollToSelection.wrappedValue = true
            selection.wrappedValue = ActivityGroups.next(
                after: selection.wrappedValue, in: rows, by: key.code == 125 ? 1 : -1
            )
        case (36, false), (76, false):  // Return, Enter
            open(selection.wrappedValue)
        case (53, false):  // Esc
            MenuToggle.toggle()
        case (15, true):  // ⌘R
            Task { await model.poll() }
        case (1, true):  // ⌘S
            showSettings()
        default:
            return false
        }
        return true
    }

    private func open(_ row: String?) {
        guard let row else { return }
        for group in activityGroups() {
            if ActivityGroups.headingID(group) == row {
                // A collapsed stack's row expands it, as clicking it does.
                if !group.folded.isEmpty {
                    return model.setStack(group.members.map(\.prURL), collapsed: false)
                }
                return model.open(group)
            }
            if let event = group.events.first(where: { ActivityGroups.eventID($0) == row }) {
                return model.open(event)
            }
        }
    }

    /// A group's right-click menu: collapse or expand its stack, and snooze (or, set to
    /// forever, hide) its pull request or every PR of its stack shown in the menu. How
    /// long is set in Settings.
    @ViewBuilder private func groupMenu(_ group: ActivityGroups.Group, in groups: [ActivityGroups.Group]) -> some View {
        let duration = model.settings.current.snoozeDuration
        let suffix = duration == .forever ? "" : " for \(duration.title)"
        let verb = duration == .forever ? "Hide" : "Snooze"
        let stack = stackMembers(of: group, in: groups)
        if !group.folded.isEmpty {
            Button("Expand the stack") { model.setStack(stack.map(\.prURL), collapsed: false) }
            Divider()
            Button("\(verb) the stack (\(stack.count) pull requests)\(suffix)") {
                model.snooze(stack.map(\.prURL))
            }
        } else {
            if stack.count > 1 {
                Button("Collapse the stack (\(stack.count) pull requests)") {
                    model.setStack(stack.map(\.prURL), collapsed: true)
                }
                Divider()
            }
            Button("\(verb) \(group.label)\(suffix)") { model.snooze([group.prURL]) }
            if stack.count > 1 {
                Button("\(verb) the stack (\(stack.count) pull requests)\(suffix)") {
                    model.snooze(stack.map(\.prURL))
                }
            }
        }
    }

    /// Every PR of the group's stack listed in the menu, folded ones included; just the
    /// group outside a stack.
    private func stackMembers(of group: ActivityGroups.Group, in groups: [ActivityGroups.Group]) -> [ActivityGroups.Group] {
        guard let bottom = group.open?.stack?.bottom else { return group.members }
        return groups.flatMap(\.members).filter { $0.open?.stack?.bottom == bottom }
    }

    private func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }

    /// Events grouped by PR, plus every open PR when the setting is on.
    private func activityGroups() -> [ActivityGroups.Group] {
        ActivityGroups.build(
            history: model.history,
            open: model.settings.current.showOpenPullRequests ? model.openPRs : nil,
            deploys: model.deploys,
            sort: model.settings.current.activitySort,
            hiding: model.snoozedURLs,
            collapsed: model.collapsedStacks
        )
    }
}

/// Sizes the menu window to its content, keeping the top edge under the menu bar.
/// A `.window`-style MenuBarExtra grows with its content but never shrinks, so when the
/// content gets shorter (the list empties, a banner goes away, a group is hidden) it sits
/// at the bottom of a window that is too tall, leaving a gap under the menu bar.
private struct FitWindowToContent: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> FittingView { FittingView() }

    func updateNSView(_ nsView: FittingView, context: Context) {
        nsView.height = height
    }

    final class FittingView: NSView {
        var height: CGFloat = 0 {
            didSet { if height != oldValue { scheduleFit() } }
        }

        // The height can be measured before this view is in the window; fit once it is.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleFit()
        }

        /// After the current layout pass, so the window isn't resized in the middle of one.
        private func scheduleFit() {
            DispatchQueue.main.async { [weak self] in self?.fit() }
        }

        private func fit() {
            guard let window else { return }
            // Never taller than the screen, whatever was measured: the window hangs from the
            // menu bar, so anything taller would run off the bottom.
            let available = window.screen?.visibleFrame.height ?? .greatestFiniteMagnitude
            let height = min(height, available)
            guard height > 0, abs(window.frame.height - height) > 0.5 else { return }
            var frame = window.frame
            frame.origin.y = frame.maxY - height
            frame.size.height = height
            window.setFrame(frame, display: true)
        }
    }
}

/// The menu's keyboard handling. The keys are read with a local event monitor limited to
/// the menu's own window: a MenuBarExtra window gives SwiftUI's focus system nothing
/// focused to send them to.
private struct MenuKeys: NSViewRepresentable {
    struct Key {
        let code: UInt16
        /// ⌘ held, with no ⌥ or ⌃.
        let command: Bool
    }

    /// Each time the menu opens.
    let onOpen: () -> Void
    /// True when the key was handled, and so shouldn't reach the window.
    let onKey: (Key) -> Bool

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ nsView: KeyView, context: Context) {
        nsView.onOpen = onOpen
        nsView.onKey = onKey
    }

    final class KeyView: NSView {
        var onOpen: () -> Void = {}
        var onKey: (Key) -> Bool = { _ in false }
        private var monitor: Any?
        private var opened: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            if let opened { NotificationCenter.default.removeObserver(opened) }
            monitor = nil
            opened = nil
            guard let window else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                let flags = event.modifierFlags.intersection([.command, .option, .control])
                guard flags.isEmpty || flags == .command else { return event }
                return self.onKey(Key(code: event.keyCode, command: flags == .command)) ? nil : event
            }
            opened = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.onOpen() }
            }
        }
    }
}

/// The list's own height, measured inside its ScrollView. A preference keeps flowing up
/// past the views that read it, so this needs a key of its own: if it shared one with
/// `MenuHeightKey`, the menu would size its window to the whole list rather than to the
/// capped ScrollView, and a long list made the window taller than the screen.
private struct ListHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// The whole menu's height, for `FitWindowToContent`.
private struct MenuHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct NotificationsOffBanner: View {
    let problem: String
    let openSettings: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "bell.slash.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Notifications are off").font(.callout.weight(.semibold))
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Turn On…", action: openSettings)
                .buttonStyle(.borderedProminent)
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.1))
    }
}

private struct UpdateBanner: View {
    let updater: Updater

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "arrow.up.circle.fill").foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                if let update = updater.available {
                    Text("Pullse \(update.version.description) is available").font(.callout.weight(.semibold))
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(updater.error != nil ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if updater.isBusy {
                ProgressView().controlSize(.small)
            } else {
                Button("What's new") { updater.openReleasePage() }
                if !updater.canInstallInPlace, !updater.hasPlaceholderBundleID, AppMover.shouldOffer {
                    Button("Move to Applications") { AppMover.move() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(updater.canInstallInPlace ? "Install" : "Download") {
                        Task { await updater.install() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08))
    }

    private var detail: String {
        switch updater.phase {
        case .downloading: return "Downloading…"
        case .installing: return "Verifying and installing…"
        case .idle, .checking:
            if let error = updater.error { return error }
            if updater.hasPlaceholderBundleID {
                return "You have \(updater.version), built without a bundle id, so it can't install releases itself."
            }
            if updater.canInstallInPlace { return "You have \(updater.version). Pullse restarts to finish." }
            return AppMover.shouldOffer
                ? "You have \(updater.version). Pullse can update itself once it's in Applications."
                : "You have \(updater.version). Move Pullse to Applications to update in place."
        }
    }
}

private struct GroupHeader: View {
    let group: ActivityGroups.Group
    let isSelected: Bool
    let onHover: (Bool) -> Void
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // The chips get a line of their own under the title, so the title keeps the
            // menu's width however many there are.
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(group.label).font(.caption.weight(.semibold).monospaced())
                        .lineLimit(1).fixedSize()
                    Text(group.title).font(.caption).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                if let pr = group.open, StatusChips.hasAny(pr) {
                    StatusChips(pr: pr)
                }
                if !group.deploys.isEmpty {
                    DeployChips(deploys: group.deploys)
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .contentShape(Rectangle())
            .background(isSelected ? Color.primary.opacity(0.06) : .clear)
        }
        .buttonStyle(.plain)
        .onHover(perform: onHover)
        // The whole title first, since the heading can cut it short, then the stack. A
        // tooltip on the title or a chip alone never shows: the button's own one wins.
        .help(tooltip)
    }

    private var tooltip: String {
        var lines = [group.title]
        if let stack = group.open?.stack { lines.append("Stacked: \(stack.description)") }
        if group.open?.inMergeQueue == true { lines.append("In the merge queue") }
        if let unresolved = group.open?.unresolvedThreads, unresolved > 0 {
            lines.append(unresolved == 1 ? "1 unresolved conversation" : "\(unresolved) unresolved conversations")
        }
        lines += group.deploys.map(\.summary)
        lines.append(group.deployRun == nil ? "Open the pull request"
            : group.deployPhase == .waiting ? "Open the workflow run to approve it" : "Open the workflow run")
        lines.append(group.open?.stack != nil ? "Right-click to collapse the stack or snooze" : "Right-click to snooze")
        return lines.joined(separator: "\n")
    }
}

/// A collapsed stack's one row, in the stack's bracket: its repository and PR numbers,
/// how its PRs stand taken together, and how much is new. Clicking it expands the stack.
private struct StackSummary: View {
    let group: ActivityGroups.Group
    let isSelected: Bool
    let onHover: (Bool) -> Void
    let action: () -> Void

    private var prs: [OpenPullRequest] { group.members.compactMap(\.open) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(repo).font(.caption.weight(.semibold).monospaced())
                        .lineLimit(1).fixedSize()
                    Text(numbers).font(.caption.monospaced()).lineLimit(1).layoutPriority(1)
                    // The bottom PR's title, which usually names what the stack is for.
                    Text(group.title).font(.caption).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                ChipFlow {
                    chip("\(group.members.count)", icon: "square.stack.3d.up", tint: .accentColor)
                    switch ci {
                    case .passing: chip("CI", icon: "checkmark", tint: .green)
                    case .failing: chip("CI", icon: "xmark", tint: .red)
                    case .running: chip("CI", icon: "clock", tint: .secondary)
                    case nil: EmptyView()
                    }
                    if approved > 0 {
                        chip("\(approved)/\(prs.count) approved", icon: "checkmark", tint: .green)
                    }
                    if changesRequested {
                        chip("Changes", icon: "exclamationmark", tint: .red)
                    }
                    let unresolved = prs.map(\.unresolvedThreads).reduce(0, +)
                    if unresolved > 0 {
                        chip("\(unresolved)", icon: "text.bubble", tint: .orange)
                    }
                    if unread > 0 {
                        chip("\(unread) new", icon: nil, tint: .accentColor)
                    } else if updates > 0 {
                        chip(updates == 1 ? "1 update" : "\(updates) updates", icon: nil, tint: .secondary)
                    }
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
            .background(isSelected ? Color.primary.opacity(0.06) : .clear)
            // The stack's bracket, closed at both ends: a stack folded into one row.
            .overlay(alignment: .leading) {
                FoldedStackBracket()
                    .frame(width: 6)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
                    .padding(.leading, 4)
            }
        }
        .buttonStyle(.plain)
        .onHover(perform: onHover)
        .help(tooltip)
    }

    /// "api", as the menu shows repositories.
    private var repo: String {
        let label = group.label
        return label.split(separator: "#").first.map(String.init) ?? label
    }

    /// "#12 #13 #14", bottom first.
    private var numbers: String {
        group.members.map { "#" + ($0.label.split(separator: "#").last.map(String.init) ?? $0.label) }
            .joined(separator: " ")
    }

    /// Failing when any PR fails, running when any is still running, passing when every
    /// PR with checks passed.
    private var ci: OpenPullRequest.CIState? {
        let states = prs.compactMap(\.ci)
        if states.contains(.failing) { return .failing }
        if states.contains(.running) { return .running }
        return states.isEmpty ? nil : .passing
    }

    private var approved: Int { prs.filter { !$0.isDraft && $0.review == .approved }.count }
    private var changesRequested: Bool { prs.contains { !$0.isDraft && $0.review == .changesRequested } }
    private var updates: Int { group.members.map(\.events.count).reduce(0, +) }
    private var unread: Int { group.members.flatMap(\.events).filter(\.isUnread).count }

    private var tooltip: String {
        var lines = group.members.map { "\($0.label) \($0.title)" }
        lines.append("Click to expand the stack")
        lines.append("Right-click to snooze it")
        return lines.joined(separator: "\n")
    }

    private func chip(_ text: String, icon: String?, tint: Color) -> some View {
        HStack(spacing: 2) {
            if let icon { Image(systemName: icon).font(.caption2.weight(.bold)) }
            Text(text)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(Capsule().fill(tint.opacity(0.12)))
    }
}

/// The bracket down the left of the open PRs in one stack, which the menu lists together.
/// Each row draws its own piece; `inset` keeps the ends level with the first and last text.
/// The ends turn in, so two stacks listed one after the other read as two brackets rather
/// than one broken line.
private struct StackLine: ViewModifier {
    /// Plain values rather than the group: SwiftUI kept drawing a stale piece of the bracket
    /// when it was handed the whole group and the stack broke up.
    let stacked: Bool
    let joinsAbove: Bool
    let joinsBelow: Bool
    /// Room above the first row of a stack, so it doesn't run into the group above it.
    let gapAbove: Bool
    let inset: CGFloat

    init(group: ActivityGroups.Group, joinsAbove: Bool, joinsBelow: Bool, inset: CGFloat) {
        stacked = group.stackedWithPrevious || group.stackedWithNext
        self.joinsAbove = joinsAbove
        self.joinsBelow = joinsBelow
        gapAbove = stacked && !group.stackedWithPrevious && !joinsAbove
        self.inset = inset
    }

    func body(content: Content) -> some View {
        // Always the same views, shown or hidden, so a change redraws them in place.
        content
            .overlay(alignment: .leading) {
                StackBracket(topEnd: !joinsAbove, bottomEnd: !joinsBelow)
                    .stroke(Color.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 6)
                    .padding(.top, joinsAbove ? 0 : inset)
                    .padding(.bottom, joinsBelow ? 0 : inset)
                    .padding(.leading, 4)
                    .opacity(stacked ? 1 : 0)
            }
            .padding(.top, gapAbove ? 6 : 0)
    }
}

/// One row's piece of `StackLine`: a vertical line along the left edge, turning right at
/// the ends of the stack.
private struct StackBracket: Shape {
    let topEnd: Bool
    let bottomEnd: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let x = rect.minX + 1
        if topEnd {
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addArc(tangent1End: CGPoint(x: x, y: rect.minY), tangent2End: CGPoint(x: x, y: rect.maxY), radius: 3)
        } else {
            path.move(to: CGPoint(x: x, y: rect.minY))
        }
        if bottomEnd {
            path.addArc(tangent1End: CGPoint(x: x, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: 3)
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        } else {
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        return path
    }
}

/// A collapsed stack's bracket: `StackBracket`'s two ends, with dots between them for
/// the pull requests folded away.
private struct FoldedStackBracket: View {
    var body: some View {
        let color = Color.accentColor.opacity(0.7)
        ZStack {
            Ends().stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            Dots().stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }

    private struct Ends: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let x = rect.minX + 1
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addArc(tangent1End: CGPoint(x: x, y: rect.minY), tangent2End: CGPoint(x: x, y: rect.maxY), radius: 3)
            path.addLine(to: CGPoint(x: x, y: rect.minY + 4))
            path.move(to: CGPoint(x: x, y: rect.maxY - 4))
            path.addArc(tangent1End: CGPoint(x: x, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: 3)
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            return path
        }
    }

    /// Evenly spaced dots between the ends, as many as fit.
    private struct Dots: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let x = rect.minX + 1, top = rect.minY + 8, bottom = rect.maxY - 8
            guard bottom > top else { return path }
            let gaps = max(1, Int((bottom - top) / 4))
            for i in 0...gaps {
                let y = top + (bottom - top) * CGFloat(i) / CGFloat(gaps)
                path.move(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + 0.01))
            }
            return path
        }
    }
}

/// The background of a merged PR's rows while its deploy is followed: orange until the
/// deploy reaches the environment, red while it waits for approval, green once approved.
enum DeployTint {
    static func color(_ phase: DeployWatch.Phase?) -> Color {
        switch phase {
        case .pending?: Color.orange.opacity(0.12)
        case .waiting?: Color.red.opacity(0.14)
        case .approved?: Color.green.opacity(0.12)
        case nil: Color.clear
        }
    }
}

/// A merged PR's deploys, one chip per environment, under its title.
private struct DeployChips: View {
    let deploys: [DeployWatch]

    var body: some View {
        ChipFlow {
            chip("Merged", icon: "arrow.triangle.merge", tint: .purple)
            ForEach(deploys) { deploy in
                switch deploy.phase {
                case .pending: chip(deploy.environment, icon: "clock", tint: .orange)
                case .waiting: chip(deploy.environment, icon: "hand.raised.fill", tint: .red)
                case .approved: chip(deploy.environment, icon: "checkmark", tint: .green)
                }
            }
        }
    }

    private func chip(_ text: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon).font(.caption2.weight(.bold))
            Text(text)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(Capsule().fill(tint.opacity(0.12)))
    }
}

/// An open PR's stack position, CI and review status, and unresolved conversations, under
/// its title in the group header.
private struct StatusChips: View {
    let pr: OpenPullRequest

    static func hasAny(_ pr: OpenPullRequest) -> Bool {
        pr.inMergeQueue || pr.stack != nil || pr.ci != nil || pr.isDraft || pr.review != nil
            || pr.unresolvedThreads > 0
    }

    var body: some View {
        ChipFlow {
            // First: once queued, the PR is on its way in and the rest matters less.
            if pr.inMergeQueue {
                chip("Q", icon: nil, tint: .purple)
            }
            if let stack = pr.stack {
                chip("\(stack.depth)/\(stack.height)", icon: "square.stack.3d.up", tint: .accentColor)
            }
            switch pr.ci {
            case .passing: chip("CI", icon: "checkmark", tint: .green)
            case .failing: chip("CI", icon: "xmark", tint: .red)
            case .running: chip("CI", icon: "clock", tint: .secondary)
            case nil: EmptyView()
            }
            if pr.isDraft {
                chip("Draft", icon: nil, tint: .secondary)
            } else {
                switch pr.review {
                case .approved: chip("Approved", icon: "checkmark", tint: .green)
                case .changesRequested: chip("Changes", icon: "exclamationmark", tint: .red)
                case .required: chip("Review", icon: nil, tint: .secondary)
                case nil: EmptyView()
                }
            }
            // Comments still waiting for an answer or a fix, whatever the review says.
            if pr.unresolvedThreads > 0 {
                chip("\(pr.unresolvedThreads)", icon: "text.bubble", tint: .orange)
            }
        }
    }

    private func chip(_ text: String, icon: String?, tint: Color) -> some View {
        HStack(spacing: 2) {
            if let icon { Image(systemName: icon).font(.caption2.weight(.bold)) }
            Text(text)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(Capsule().fill(tint.opacity(0.12)))
    }
}

/// Chips in a row that wraps to another line when they don't fit, so a merged PR followed
/// into many environments doesn't make its row wider than the menu. Each chip keeps its
/// own size.
private struct ChipFlow: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = arrange(subviews, width: proposal.width ?? .infinity)
        let width = frames.map(\.maxX).max() ?? 0
        let height = frames.map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrange(subviews, width: bounds.width)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    /// Each chip's frame, left to right, starting a new line when the next one would pass
    /// `width`. A chip wider than `width` on its own still gets a line to itself.
    private func arrange(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}

// Views keep their state as plain `State` rather than `@State`: in the macOS 27 SDK
// `@State` is a macro whose plugin ships only with Xcode, and this builds with the
// Command Line Tools too.
private struct EventRow: View {
    let event: PREvent
    let isSelected: Bool
    let onHover: (Bool) -> Void
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .frame(width: 16)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(event.headline)
                            .font(.callout.weight(event.isUnread ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(event.date, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if !event.snippet.isEmpty {
                        Text(event.snippet)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Circle()
                    .fill(event.isUnread ? Color.accentColor : .clear)
                    .frame(width: 6, height: 6)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(isSelected ? Color.primary.opacity(0.06) : .clear)
        }
        .buttonStyle(.plain)
        .onHover(perform: onHover)
    }

    private var icon: String {
        switch event.kind {
        case .comment: return "text.bubble"
        case .review:
            return event.isNegative ? "exclamationmark.circle" :
                event.headline.hasSuffix("approved") ? "checkmark.seal" : "eye"
        case .ci: return event.isNegative ? "xmark.octagon" : "checkmark.circle"
        case .mention: return "at"
        case .condition: return conditionRule?.symbol ?? "arrow.triangle.merge"
        case .test: return "bell.badge"
        case .deploy: return event.isNegative ? "hand.raised.fill" : "shippingbox"
        }
    }

    private var tint: Color {
        if event.isNegative { return .red }
        if event.kind == .review, event.headline.hasSuffix("approved") { return .green }
        if event.kind == .ci || event.kind == .deploy { return .green }
        if event.kind == .condition, conditionRule?.tint == .positive { return .green }
        return .accentColor
    }

    private var conditionRule: PRConditionRule? {
        event.condition.flatMap(PRConditions.rule(for:))
    }
}
