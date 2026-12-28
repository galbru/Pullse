# Changelog

All notable changes to Pullse are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and versions follow
[Semantic Versioning](https://semver.org/). Every merge to main with notes under
Unreleased is released, and the headings decide the bump: Fixed or Security is a patch,
Added, Changed, Deprecated or Removed is a minor, and Breaking is a major.

## [Unreleased]

## [0.20.1] - 2026-12-28

### Fixed
- The menu no longer shifts sideways and cuts off both edges when a merged pull request is
  followed into many environments: its chips (and any other row of chips) now wrap onto
  another line.

## [0.20.0] - 2026-12-27

### Added
- Collapse a stack to one row: right-click any of its pull requests and choose **Collapse
  the stack**. The row shows the stack's repository, numbers and first title, its CI
  and reviews taken together, and how much is new; click it to expand. A stack stays
  collapsed across restarts, when its bottom pull request merges, and when one is
  opened on top.

### Changed
- Settings has a new **Menu** tab, so no page is long: what the menu lists, its order and
  Snooze moved there from Notifications, and the filters (bots, drafts, muted
  repositories) moved to GitHub. Settings explain themselves in a line under each, the
  CI results choice shows only while CI results notify, and every tab has the same
  height, so the window no longer changes size as you switch tabs. On a screen too
  short for it, the page scrolls instead of running under the Dock.

## [0.19.0] - 2026-12-23

### Added
- Snooze a pull request, or its whole stack, from the menu (right-click): it leaves the
  menu and stops notifying for 1 hour, 12 hours, 1 day, 3 days, 1 week, or for good, as
  set in Settings → Notifications → Snooze. Its activity meanwhile shows when it's back.
  **Show All Again** in the same place brings back everything snoozed.

## [0.18.0] - 2026-12-22

### Added
- Choose how the menu orders pull requests (Settings → Notifications → Order): by recent
  activity (as before), by repository and number, or newest opened first. A stack's pull
  requests stay together in every order.

## [0.17.0] - 2026-12-16

### Added
- An open pull request with unresolved review conversations shows how many in an orange
  chip next to its CI and review status, and hovering over its heading says so.

## [0.16.1] - 2026-11-24

### Fixed
- Deploys of pull requests merged through the merge queue are followed again. Pullse took
  the queue's finished checks for the end of the merge's workflows and dropped the merge in
  the seconds before its deploy started. Pull requests merged together, such as a stack,
  now all follow the deploy of the top one, which is the only one GitHub runs the
  workflows for.

## [0.16.0] - 2026-11-23

### Changed
- Checking GitHub is about three times faster for someone with many open pull requests.
  Pullse now sends its requests for pull request details, mentions and deploys at the same
  time instead of one after another.

## [0.15.0] - 2026-11-23

### Added
- Stacked pull requests are marked in the menu. When one of your open pull requests is
  based on another one's branch, its heading shows where it sits in the stack ("2/3", with
  the pull requests above and below it on hover). A stack's pull requests are listed together,
  bottom first, joined by a bracket, where the newest activity on any of them puts the stack.
- A purple "Q" chip on an open pull request that is waiting in the merge queue.
- Merged pull requests whose deploy needs approval stay in the menu: orange while the
  GitHub Actions workflow heads for an environment with required reviewers, red while the
  deploy waits for approval, and green once it's approved or a later commit's deploy took
  it out. Clicking one opens its workflow run, where a waiting deploy is approved. Pullse
  notifies when a deploy starts waiting and when it's approved. Repositories
  without such an environment are left alone; `deployEnvironments` in the settings file
  names the environments by hand.

### Changed
- An open pull request's status chips (CI, review, draft, stack) are on their own line
  under its title in the menu, so the title is no longer cut short to make room for them.
- Checks that are still running show a clock on the CI chip instead of "…".
- Hovering over a pull request's heading in the menu shows its whole title.

### Fixed
- A pull request whose checks passed no longer shows failing CI in the menu because of an
  older run that a newer run of the same job replaced (cancelled by the next push, or
  fixed by a re-run). GitHub's combined status still counts that run; the pull request
  page doesn't.

## [0.14.0] - 2026-11-10

### Changed
- New installs list your open pull requests in the menu from the start ("Show open pull
  requests in the menu" is now on by default), so the menu no longer counts open pull
  requests it doesn't show. A settings file that already has the setting keeps its value.

## [0.13.1] - 2026-10-22

### Fixed
- Open pull requests no longer disappear from the menu between checks. GitHub's search
  sometimes left whole repositories out of its results, so a pull request could vanish
  until the next refresh, the menu could show "Nothing yet", and new activity on it could
  go unnotified. Pullse now lists your open pull requests from your account instead of
  searching for them.

## [0.13.0] - 2026-10-22

### Added
- An "Ignore draft pull requests" filter under Settings → Filters. While it's on, your
  draft pull requests send no notifications and aren't listed in the menu. Activity on a
  draft is skipped, not saved for later, so marking it ready doesn't replay it.

## [0.12.0] - 2026-10-11

### Added

- An app icon, a heartbeat line between two commits, on notifications and in Finder.

## [0.11.2] - 2026-10-10

### Fixed
- Pullse works with many open pull requests. With about 40 or more, fetching them all at
  once ran past GitHub's time limit and the menu showed GitHub's HTTP 504 error page. They
  are now fetched 15 at a time, up to 100 (it used to stop at 50).
- A GitHub error in the menu is now one short line, not the start of GitHub's HTML error
  page.

## [0.11.1] - 2026-10-08

### Fixed
- A copy of Pullse built from source without a bundle id no longer offers to install
  updates it can't install. It shows Download, which opens the release page, and says why.

## [0.11.0] - 2026-10-08

### Added
- A notification when one of your open pull requests becomes ready to merge: approved,
  no conflicts, not a draft, and every check green. It fires on the change, stays quiet
  while the pull request is still ready, and fires again if the pull request leaves that
  state and comes back, replacing the earlier one in the menu. Turn it off under
  Notifications.

## [0.10.2] - 2026-10-05

### Fixed
- The menu opens normally again with a long activity list. It could grow taller than the
  screen and show as an empty, see-through window.

## [0.10.1] - 2026-10-05

### Fixed
- "Send test notification" in Settings now briefly turns into a green "Sent" (or an orange
  "Added to the menu only" when macOS isn't showing Pullse's notifications), instead of
  giving no sign that it worked.

## [0.10.0] - 2026-10-04

### Added
- A keyboard shortcut to open and close the menu from any app. Record one in Settings →
  App → Keyboard; there's none until you do.
- Keyboard control in the menu: ↑ ↓ move between pull requests and items, Return opens the
  selected one on GitHub, ⌘R refreshes, ⌘S opens Settings and Esc closes the menu.

## [0.9.1] - 2026-10-02

### Fixed
- Open pull requests in muted repositories are no longer listed in the menu, and the open
  pull request count leaves them out.
- After changing the organization, the menu no longer lists the previous organization's
  pull requests until the new one has been checked.
- A pull request's heading in the menu can be clicked anywhere across its row, not only on
  its title.
- Clicking the test notification's heading in the menu opens the Pullse repository, like
  its row does.

## [0.9.0] - 2026-10-01

### Added
- "Show open pull requests in the menu" in Settings → Notifications lists every open pull
  request you authored, with its CI and review status, even when there's no new activity
  on it. Clicking a pull request's heading in the menu opens it.

### Fixed
- The menu no longer opens with a gap under the menu bar after its list gets shorter.

## [0.8.1] - 2026-09-28

### Security
- Clicking a notification or activity item only opens GitHub pages over https. A CI
  link set by the reporting integration to anything else (another site, `file://`,
  `smb://`, another app's URL scheme) now opens the pull request's checks page instead.

## [0.8.0] - 2026-09-28

### Changed
- Automatic updates wait while the menu or Settings is open, so Pullse never restarts
  while you're using it.

### Added
- "Notify me after Pullse updates" in Settings → Updates, to turn off the "Pullse updated
  to x.y.z" notification.

## [0.7.0] - 2026-09-28

### Added
- A downloaded copy that macOS runs from a temporary location (or from Downloads) offers
  to move itself to Applications, so it can update itself from then on. The update banner
  and Settings → Updates offer the same move instead of a Download button.

## [0.6.0] - 2026-09-24

### Added
- When "Check now" (or any check) finds a new version, the Updates tab shows it with
  What's new and Install buttons, so there's no need to go back to the menu.

## [0.5.0] - 2026-09-24

### Changed
- Updates are checked every hour instead of every 6 hours.

### Fixed
- "Checked … ago" in Settings now keeps counting instead of freezing at the time the
  window opened.

## [0.4.0] - 2026-09-24

### Changed
- Settings is split into tabs listed down the left: GitHub, Notifications (with the
  filters), Updates and App. A dot marks a tab that needs attention.

## [0.3.0] - 2026-09-24

### Added
- Right-click (or Control-click) the menu bar icon for a menu with About Pullse (opens
  the GitHub repository), Settings and Quit.

## [0.2.0] - 2026-09-24

### Changed
- "Clear" moved from Settings to the menu, next to "Mark all read".

## [0.1.0] - 2026-09-23

### Added
- Menu bar app that notifies about new comments, reviews, CI results and @mentions on
  your pull requests in one GitHub organization, each type toggleable.
- Bots are muted by default, with a toggle and per-repository muting.
- Menu listing recent activity grouped by pull request, with unread markers.
- Settings kept in `~/.config/pullse/settings.json`, outside the repository.
- Read-only GitHub access using the local `gh` login.
- Version shown in the app, update checks against GitHub releases, and optional automatic
  updates.
- GitHub Actions: pull requests are built and tested with downloadable artifacts, and
  every push to main with changelog notes is released automatically, with a version bump and
  notes from this changelog.
- A warning in the menu and in Settings when macOS isn't showing Pullse's notifications,
  with a button to the right System Settings page.
- "Send test notification" also adds a test item to the activity list, linking to the
  Pullse repository.
