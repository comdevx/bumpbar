import Foundation
import Observation
import os
import BumpbarCore

public enum SourceToggle: String, CaseIterable, Sendable {
    case homebrew, npm, pnpm, rustup, uv, appStore, macOS

    public var target: CheckTarget {
        switch self {
        case .homebrew: .homebrew
        case .npm: .npm
        case .pnpm: .pnpm
        case .rustup: .rustup
        case .uv: .uv
        case .appStore: .appStore
        case .macOS: .macOS
        }
    }

    /// Row label in Settings.
    public var title: String {
        switch self {
        case .homebrew: "Homebrew"
        case .npm: "npm global"
        case .pnpm: "pnpm global"
        case .rustup: "Rust (rustup)"
        case .uv: "uv tools"
        case .appStore: "App Store"
        case .macOS: "macOS"
        }
    }

    /// Name in the check progress line ("Checking macOS updates… · 7 of 7").
    var progressName: String { self == .macOS ? "macOS updates" : shortName }

    /// Name in the "Everything is up to date" list.
    var shortName: String {
        switch self {
        case .homebrew: "Homebrew"
        case .appStore: "App Store"
        case .npm: "npm"
        case .pnpm: "pnpm"
        case .rustup: "Rust"
        case .uv: "uv"
        case .macOS: "macOS"
        }
    }
}

/// Where a running check is: the source, its position among the enabled sources, and when it began.
public struct CheckProgress: Equatable, Sendable {
    public var name: String
    public var index: Int
    public var total: Int
    public var startedAt: Date
    public init(name: String, index: Int, total: Int, startedAt: Date) {
        self.name = name; self.index = index; self.total = total; self.startedAt = startedAt
    }
}

/// UI state and actions. Drives `SourceChecker` and `UpdateRunner` through `Checking` / `Updating`.
@MainActor
@Observable
public final class AppModel {
    // MARK: Tunables (plan decisions)
    public static let filterThreshold = 15      // filter box and compact groups above this many items
    public static let maxSafeVisible = 5        // safe items shown per group before "Show N more"
    public static let sampleNames = 4

    // MARK: Dependencies
    @ObservationIgnored private let checker: any Checking
    @ObservationIgnored private let runner: any Updating
    @ObservationIgnored private let system: any SystemActions
    @ObservationIgnored private let logReader: any LogReading
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @Sendable () -> Date
    /// Waits for the copy feedback to end; tests replace it with a gate they open by hand.
    @ObservationIgnored private let pause: @Sendable (TimeInterval) async -> Void
    @ObservationIgnored private var copyTasks: [CopyTarget: Task<Void, Never>] = [:]
    /// Frame 15: the item whose copy icon shows the green check, and the log button that reads "Copied".
    public private(set) var copiedItemID: String?
    public private(set) var copiedLogButton: LogCopyButton?
    public static let copyFeedbackSeconds: TimeInterval = 1.5
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored public let currentMacOSVersion: String
    @ObservationIgnored private let notifier: (any Notifying)?
    @ObservationIgnored private let resultsStore: ResultsStore?
    @ObservationIgnored private let runStateStore: RunStateStore?
    @ObservationIgnored private let loginItem: (any LoginItemControlling)?
    /// nil: no release lookup (QA and demo launches, most tests).
    @ObservationIgnored private let releaseFetcher: (any ReleaseFetching)?
    /// nil: no advisory lookup (QA and demo launches, most tests). Same wiring rule as `releaseFetcher`.
    @ObservationIgnored private let advisoryLookup: AdvisoryLookup?
    /// Advisory ids already announced by a notification (persisted next to last-results.json when a store is given).
    @ObservationIgnored private let notifiedStore: NotifiedAdvisoryStore?
    @ObservationIgnored private var notifiedAdvisoryKeys: Set<String>
    @ObservationIgnored private(set) var appVersion: String
    @ObservationIgnored private var releaseTask: Task<Void, Never>?
    /// Pause after a wake before checking (the network needs a moment). Tests pass 0.
    @ObservationIgnored private let wakeDelay: TimeInterval
    /// App shell hooks for quitting: confirm while a run is active, wipe secrets, terminate.
    @ObservationIgnored public var confirmQuitDuringRun: @MainActor () -> Bool = { true }
    @ObservationIgnored public var beforeTerminate: @MainActor () -> Void = {}
    @ObservationIgnored public var terminateApp: @MainActor () -> Void = {}
    /// Fires about once a second while a check runs (refreshes the elapsed seconds); tests pass their own stream.
    @ObservationIgnored private let ticker: @Sendable () -> AsyncStream<Void>
    /// The check that opening a stale popover started (D-013 task 14); one at a time.
    @ObservationIgnored private var autoCheckTask: Task<Void, Never>?
    @ObservationIgnored private var checkTickTask: Task<Void, Never>?
    /// Off for QA and demo launches: they must never start a real check.
    @ObservationIgnored public var autoCheckOnOpen = true
    @ObservationIgnored private var scheduleTimer: Timer?
    @ObservationIgnored private var schedulingStarted = false
    @ObservationIgnored private var runTask: Task<Void, Never>?
    /// Reloads the viewed log from its file while its attempt is running (the runner streams output into it).
    @ObservationIgnored private var logFollowTask: Task<Void, Never>?
    @ObservationIgnored private let logPollInterval: TimeInterval
    /// Set by Retry: the window follows the item's new attempt as soon as its log file exists.
    @ObservationIgnored private var followRetriedItem = false

    // MARK: Check results
    public private(set) var results: [CheckTarget: SourceResult] = [:] {
        didSet { pruneDetails() }
    }
    /// The security row whose inline details are open (one at a time, never persisted).
    public private(set) var openDetailsID: String?
    public private(set) var lastChecked: Date?
    public private(set) var isChecking = false
    /// The check is past the source checks and looks up security advisories (the subtitle says so instead of
    /// naming the last source).
    public private(set) var isLookingUpAdvisories = false
    /// The source being checked: its position among the enabled sources and when it began.
    public private(set) var checkProgress: CheckProgress?
    /// Counts ticker beats while checking; reading it in `popoverState` re-renders the elapsed seconds.
    public private(set) var checkTicks = 0
    /// Next daily check (nil until scheduling starts).
    public private(set) var nextScheduledRun: Date?
    public private(set) var loginStatus: LoginItemStatus = .notRegistered
    public private(set) var loginError: String?
    /// Latest GitHub release seen by a successful lookup; a failed lookup keeps the previous value.
    public private(set) var latestRelease: LatestRelease?
    /// Version whose banner the user hid (persisted).
    public private(set) var dismissedUpdateVersion: String?

    // MARK: Run progress
    public private(set) var runItems: [ItemRunState] = []
    public private(set) var isRunning = false
    public private(set) var stopRequested = false
    public private(set) var runFinished = false
    public private(set) var runNote: String?
    public private(set) var logTails: [String: String] = [:]

    // MARK: Views state
    public var filterText = ""
    public private(set) var viewedLog: LogContent?
    /// Short result of the attempt a Retry replaced ("Warning (timed out)"); shown as "Previous attempt: ..." once the
    /// retry is Done. Cleared whenever another log is opened.
    public private(set) var previousAttempt: String?
    public private(set) var expandedMore: Set<UpdateGroup> = []
    /// Groups whose "N major updates" row is open (persisted, like `collapsedGroups`).
    public private(set) var expandedMajor: Set<UpdateGroup> {
        didSet { defaults.set(expandedMajor.map(\.rawValue).sorted(), forKey: Keys.expandedMajor) }
    }

    // MARK: Settings (UserDefaults-backed)
    /// With a real login item this mirrors `SMAppService` (change it with `setOpenAtLogin`); without one it is a plain setting.
    public var openAtLogin: Bool { didSet { if loginItem == nil { defaults.set(openAtLogin, forKey: Keys.openAtLogin) } } }
    public var notifyOnNew: Bool { didSet { defaults.set(notifyOnNew, forKey: Keys.notify) } }
    public var dailyTime: DailyTime {
        didSet {
            defaults.set(dailyTime.hour, forKey: Keys.hour); defaults.set(dailyTime.minute, forKey: Keys.minute)
            if schedulingStarted { armTimer() }
        }
    }
    public private(set) var disabledSources: Set<SourceToggle> {
        didSet { defaults.set(disabledSources.map(\.rawValue).sorted(), forKey: Keys.disabledSources) }
    }
    public private(set) var collapsedGroups: Set<UpdateGroup> {
        didSet { defaults.set(collapsedGroups.map(\.rawValue).sorted(), forKey: Keys.collapsed) }
    }

    enum Keys {
        static let openAtLogin = "openAtLogin", notify = "notifyOnNew", hour = "dailyHour", minute = "dailyMinute"
        static let disabledSources = "disabledSources", collapsed = "collapsedGroups"
        static let dismissedAppUpdate = "dismissedAppUpdateVersion", expandedMajor = "expandedMajorGroups"
    }

    public init(
        checker: any Checking, runner: any Updating,
        system: any SystemActions = WorkspaceSystemActions(), logReader: any LogReading = FileLogReader(),
        defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = .current,
        notifier: (any Notifying)? = nil, resultsStore: ResultsStore? = nil, runStateStore: RunStateStore? = nil,
        loginItem: (any LoginItemControlling)? = nil, wakeDelay: TimeInterval = 10, logPollInterval: TimeInterval = 1,
        releaseFetcher: (any ReleaseFetching)? = nil, appVersion: String = BumpbarCore.version,
        advisoryFetcher: (any AdvisoryFetching)? = nil, notifiedStore: NotifiedAdvisoryStore? = nil,
        ticker: @escaping @Sendable () -> AsyncStream<Void> = AppModel.everySecond,
        pause: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
        currentMacOSVersion: String = {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        }()
    ) {
        self.checker = checker; self.runner = runner; self.system = system; self.logReader = logReader
        self.defaults = defaults; self.now = now; self.calendar = calendar; self.currentMacOSVersion = currentMacOSVersion
        self.notifier = notifier; self.resultsStore = resultsStore; self.runStateStore = runStateStore
        self.loginItem = loginItem; self.wakeDelay = wakeDelay; self.logPollInterval = logPollInterval
        self.advisoryLookup = advisoryFetcher.map(AdvisoryLookup.init(fetcher:))
        self.notifiedStore = notifiedStore; notifiedAdvisoryKeys = notifiedStore?.load() ?? []
        self.releaseFetcher = releaseFetcher; self.appVersion = appVersion; self.ticker = ticker; self.pause = pause
        dismissedUpdateVersion = defaults.string(forKey: Keys.dismissedAppUpdate)
        openAtLogin = loginItem.map { $0.status == .enabled } ?? defaults.object(forKey: Keys.openAtLogin) as? Bool ?? false
        if let loginItem { loginStatus = loginItem.status }
        notifyOnNew = defaults.object(forKey: Keys.notify) as? Bool ?? true
        dailyTime = DailyTime(hour: defaults.object(forKey: Keys.hour) as? Int ?? 9, minute: defaults.object(forKey: Keys.minute) as? Int ?? 0)
        disabledSources = Set((defaults.stringArray(forKey: Keys.disabledSources) ?? []).compactMap(SourceToggle.init(rawValue:)))
        collapsedGroups = Set((defaults.array(forKey: Keys.collapsed) as? [Int] ?? []).compactMap(UpdateGroup.init(rawValue:)))
        expandedMajor = Set((defaults.array(forKey: Keys.expandedMajor) as? [Int] ?? []).compactMap(UpdateGroup.init(rawValue:)))
    }

    public static let everySecond: @Sendable () -> AsyncStream<Void> = {
        AsyncStream { c in
            let t = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); c.yield() } }
            c.onTermination = { _ in t.cancel() }
        }
    }

    // MARK: Derived data

    public func isEnabled(_ s: SourceToggle) -> Bool { !disabledSources.contains(s) }

    public func setEnabled(_ s: SourceToggle, _ on: Bool) {
        if on { disabledSources.remove(s) } else { disabledSources.remove(s); disabledSources.insert(s) }
        if !on { results[s.target] = nil }
    }

    public var enabledTargets: [CheckTarget] { SourceToggle.allCases.filter(isEnabled).map(\.target) }

    /// Items of the enabled sources in group order (core run order), input order inside a group.
    public var allItems: [UpdateItem] {
        CheckTarget.allCases.filter { enabledTargets.contains($0) }.flatMap { results[$0]?.items ?? [] }
    }

    public var totalCount: Int { allItems.count }
    /// Items "Update all" runs: never notify-only ones.
    public var runnableItems: [UpdateItem] { RunPlanner.runnable(allItems) }
    public var updateAllCount: Int { runnableItems.count }
    public var passwordCount: Int { runnableItems.filter(\.needsPassword).count }
    public var skippedCount: Int { totalCount - updateAllCount }
    public var footerNote: String? {
        var parts: [String] = []
        if passwordCount > 0 { parts.append("\(passwordCount) \(passwordCount == 1 ? "asks" : "ask") for password") }
        if skippedCount > 0 { parts.append("\(skippedCount) skipped") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    public var showsFilter: Bool { totalCount > Self.filterThreshold }
    public var isBusy: Bool { isChecking || isRunning }

    public var iconState: MenuBarIconState {
        if isBusy { return .busy }
        return totalCount == 0 ? .none : .count(totalCount)
    }
    public var iconBadge: String? { MenuBarIconState.badgeText(for: totalCount) }

    // MARK: Popover state

    public var popoverState: PopoverState {
        var s = PopoverState()
        s.isBusy = isBusy
        s.subtitle = subtitleText()
        s.update = availableRelease.map { UpdateBanner(latest: $0.version, current: appVersion) }
        if s.update == nil {
            if let r = latestRelease, !VersionPolicy.isNewerRelease(current: appVersion, latest: r.version) {
                s.versionLine = .latest(appVersion)
            } else {
                s.versionLine = .plain(appVersion)
            }
        }
        if isRunning || !runItems.isEmpty {
            buildRunState(&s)
            return s
        }
        s.title = switch totalCount { case 0: "No updates"; case 1: "1 update available"; default: "\(totalCount) updates available" }
        if isChecking { s.subtitle = checkSubtitle() }
        if totalCount == 0 {
            s.mode = .empty
            s.emptySources = CheckTarget.allCases
                .compactMap { t in SourceToggle.allCases.first { $0.target == t } }
                .filter(isEnabled).map(\.shortName).joined(separator: " · ")
            return s
        }
        if showsFilter { s.filterPlaceholder = "Filter \(totalCount) updates"; s.filterText = filterText }
        s.groups = buildGroups()
        s.footer = .updateAll(count: updateAllCount, note: footerNote)
        return s
    }

    /// "Checking npm… · 3 of 7", plus " · 24 s" once one source has run longer than 10 s (frame 14).
    private func checkSubtitle() -> String {
        _ = checkTicks   // observed: the ticker re-renders the elapsed seconds
        if isLookingUpAdvisories { return "Checking security advisories…" }
        guard let p = checkProgress else { return "Checking…" }
        var text = "Checking \(p.name)… · \(p.index) of \(p.total)"
        let elapsed = now().timeIntervalSince(p.startedAt)
        if elapsed > Self.slowSourceSeconds { text += " · \(Int(elapsed)) s" }
        return text
    }
    public static let slowSourceSeconds = 10.0

    private func subtitleText() -> String {
        if let runNote, runFinished { return runNote }
        let next = Schedule.nextRun(after: now(), at: dailyTime, calendar: calendar)
        let last = lastChecked.map { "Last checked \(dayTime($0))" } ?? "Not checked yet"
        return "\(last) · next \(dayTime(next))"
    }

    func dayTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar; f.timeZone = calendar.timeZone
        f.dateFormat = "HH:mm"
        let time = f.string(from: date)
        let today = calendar.startOfDay(for: now())
        let day = calendar.startOfDay(for: date)
        let diff = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        switch diff {
        case 0: return "today \(time)"
        case 1: return "tomorrow \(time)"
        case -1: return "yesterday \(time)"
        default:
            f.dateFormat = "MMM d HH:mm"
            return f.string(from: date)
        }
    }

    private func version(_ item: UpdateItem) -> String? {
        item.currentVersion ?? (item.source == .macOS ? currentMacOSVersion : nil)
    }

    private func tags(for item: UpdateItem) -> [RowTag] {
        var t: [RowTag] = []
        if item.needsPassword { t.append(.password) }
        // A security row's capsule takes the single badge slot: it replaces MAJOR and RESTART.
        if item.isSecurityFix { return t }
        let majorBump = item.notifyOnly == .major || (item.notifyOnly == .macOS && version(item).map { VersionPolicy.isMajorBump(from: $0, to: item.latestVersion) } == true)
        if majorBump { t.append(.major) }
        if item.restartRequired { t.append(.restart) }
        return t
    }

    /// Capsule level and advisories of a security row; nil for every other row.
    private func securityInfo(for item: UpdateItem) -> SecurityInfo? {
        guard item.isSecurityFix else { return nil }
        let open = openDetailsID == item.id
        if item.securityOnlyRelease && item.highestSeverity == nil { return SecurityInfo(level: .macOS, open: open) }
        let lines = item.advisories.filter { $0.severity.earnsBadge }.map { AdvisoryLine(id: $0.id, severity: $0.severity, summary: $0.summary) }
        return SecurityInfo(level: item.highestSeverity == .critical ? .critical : .high, advisories: lines, open: open)
    }

    /// "npm", "pnpm", "uv": the version line of a security row names its source (it left its source group).
    private func sourceName(_ item: UpdateItem) -> String? {
        switch item.source {
        case .npm: "npm"
        case .pnpm: "pnpm"
        case .uv: "uv"
        default: nil
        }
    }

    private func row(_ item: UpdateItem) -> RowState {
        let trailing: RowTrailing = switch item.notifyOnly {
        case .major: .copyAndUpdate
        case .macOS: .openSoftwareUpdate
        case nil: .update
        }
        let security = securityInfo(for: item)
        return RowState(id: item.id, name: item.displayName, sourcePrefix: security == nil ? nil : sourceName(item),
                        from: version(item), to: item.latestVersion,
                        extra: security != nil && item.notifyOnly == .major ? "major" : nil,
                        tags: tags(for: item), trailing: trailing, copied: copiedItemID == item.id, security: security)
    }

    /// Security rows sort by severity (critical, high, macOS security), then by name.
    private func securityOrder(_ a: UpdateItem, _ b: UpdateItem) -> Bool {
        func rank(_ i: UpdateItem) -> Int { i.highestSeverity == .critical ? 0 : (i.highestSeverity != nil ? 1 : 2) }
        if rank(a) != rank(b) { return rank(a) < rank(b) }
        let c = a.displayName.localizedCaseInsensitiveCompare(b.displayName)
        return c != .orderedSame ? c == .orderedAscending : a.id < b.id
    }

    private func matches(_ item: UpdateItem) -> Bool {
        let q = filterText.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        return item.displayName.localizedCaseInsensitiveContains(q) || item.name.localizedCaseInsensitiveContains(q)
    }

    private func buildGroups() -> [GroupState] {
        let many = showsFilter
        let filtering = !filterText.trimmingCharacters(in: .whitespaces).isEmpty
        let items = allItems
        var groups: [GroupState] = []
        // "Security fixes" first: always expanded, never behind a collapsed group, "N major updates" or "Show N more".
        // Its rows leave their source groups (the source counts drop by the moved rows).
        let secured = items.filter(\.isSecurityFix).sorted(by: securityOrder)
        let securedShown = secured.filter(matches)
        if !secured.isEmpty, !(filtering && securedShown.isEmpty) {
            var sec = GroupState(id: Self.securityGroupID, title: "Security fixes", count: secured.count, rows: securedShown.map(row))
            sec.isSecurity = true
            groups.append(sec)
        }
        for g in UpdateGroup.allCases {
            let all = items.filter { $0.source.group == g && !$0.isSecurityFix }
            if all.isEmpty { continue }
            let shown = all.filter(matches)
            if filtering && shown.isEmpty { continue }
            let runnable = all.filter { $0.notifyOnly == nil }
            var state = GroupState(id: String(g.rawValue), title: g.title, count: all.count)
            if g == .appStore && !many { state.link = .openAppStore }
            else if !runnable.isEmpty {
                let truncated = many && runnable.count > Self.maxSafeVisible
                state.link = .updateGroup(truncated && !(collapsedGroups.contains(g)) ? "Update group (\(runnable.count))" : "Update group")
            }
            // Collapsed groups (long lists only) show nothing below the header; short lists cannot collapse.
            state.collapsed = many ? (filtering ? false : collapsedGroups.contains(g)) : nil
            if state.collapsed != true {
                // Majors never sit among the other rows: they live in one "N major updates" row at the top (D-013).
                let inline = shown.filter { $0.notifyOnly != .major }
                let majors = shown.filter { $0.notifyOnly == .major }
                if !majors.isEmpty {
                    let open = filtering || expandedMajor.contains(g)
                    state.major = MajorState(count: majors.count, expanded: open, rows: open ? majors.map(row) : [])
                }
                if !many {
                    state.rows = inline.map(row)
                } else {
                    let limit = filtering || expandedMore.contains(g) ? inline.count : Self.maxSafeVisible
                    var visible: [UpdateItem] = []
                    var hidden: [UpdateItem] = []
                    var safeSeen = 0
                    for item in inline {
                        if item.notifyOnly == nil {
                            if safeSeen < limit { visible.append(item) } else { hidden.append(item) }
                            safeSeen += 1
                        } else { visible.append(item) }
                    }
                    state.rows = visible.map(row)
                    if !hidden.isEmpty {
                        let names = hidden.prefix(Self.sampleNames).map(\.displayName).joined(separator: ", ")
                        state.more = MoreState(count: hidden.count, sample: names + (hidden.count >= Self.sampleNames ? "…" : ""))
                    }
                }
            }
            groups.append(state)
        }
        return groups
    }

    public static let securityGroupID = "security"

    // MARK: Security details (D-014)

    /// Whole-row toggle of a security row: opens its details and closes any other (one at a time). While a run shows,
    /// rows that are part of it are status rows and do not toggle; the others (16Y-D) still do.
    public func toggleSecurityDetails(_ id: String) {
        guard !runItems.contains(where: { $0.item.id == id }), allItems.contains(where: { $0.id == id && $0.isSecurityFix }) else { return }
        openDetailsID = openDetailsID == id ? nil : id
    }

    /// The popover closed (lost key): the details do not stay open for the next time.
    public func popoverClosed() { openDetailsID = nil }

    /// Closes the details when their row left the security list (updated, no longer offered, source disabled).
    private func pruneDetails() {
        guard let id = openDetailsID, !allItems.contains(where: { $0.id == id && $0.isSecurityFix }) else { return }
        openDetailsID = nil
    }

    /// Opens the page of one advisory of a security row. The URL comes from the validated id
    /// (`SecurityAdvisory.url`), never from a payload; nothing opens for an unknown item or advisory id.
    public func openAdvisory(itemID: String, advisoryID: String) {
        guard let advisory = item(id: itemID)?.advisories.first(where: { $0.id == advisoryID }), let url = advisory.url else { return }
        system.openURL(url)
    }

    public func openAppleSecurityReleases() { system.openURL(SecurityAdvisory.appleSecurityReleasesURL) }

    // MARK: Run state

    private func statusOf(_ s: ItemStatus) -> RowStatus {
        switch s {
        case .queued: .queued
        case .updating: .updating
        case .done: .done
        case .failed: .failed
        case .skipped: .skipped
        case .warning: .warning
        case .interrupted: .interrupted
        }
    }

    private func buildRunState(_ s: inout PopoverState) {
        s.mode = .running
        let total = runItems.count
        if isRunning {
            let position = (runItems.firstIndex { $0.status == .updating }).map { $0 + 1 } ?? min(total, runItems.filter { $0.status.isFinal }.count + 1)
            s.title = "Updating \(position) of \(total)"
            s.subtitle = stopRequested ? "Stopping after the current item" : "You can close this window; updates keep running"
        } else {
            let failed = runItems.filter { if case .failed = $0.status { true } else { false } }.count
            let done = runItems.filter { $0.status == .done }.count
            s.title = failed > 0 ? "\(done) updated, \(failed) failed" : "\(done) updated"
            s.subtitle = runNote ?? ""
        }
        func rowState(_ st: ItemRunState, prefixed: Bool) -> RowState {
            let status = statusOf(st.status)
            let canLog = st.logPath != nil && { if case .failed = st.status { return true }; if case .warning = st.status { return true }; return false }()
            var r = row(st.item)
            if prefixed { r.sourcePrefix = st.item.source.group.title }   // security rows keep their "npm · " prefix
            r.trailing = .status(status, canViewLog: canLog)
            r.security?.open = false
            r.logTail = logTails[st.item.id]
            return r
        }
        var groups: [GroupState] = []
        // Security rows that are not part of the run stay visible with a disabled Update (frame 16L-1).
        let runIDs = Set(runItems.map(\.item.id))
        var secured: [(item: UpdateItem, row: RowState)] = runItems.filter { !$0.item.needsPassword && $0.item.isSecurityFix }
            .map { ($0.item, rowState($0, prefixed: false)) }
        for item in allItems where item.isSecurityFix && !runIDs.contains(item.id) {
            var r = row(item)
            switch r.trailing {
            case .update: r.trailing = .updateDisabled
            case .copyAndUpdate: r.trailing = .copyAndUpdateDisabled
            default: break
            }
            secured.append((item, r))
        }
        secured.sort { securityOrder($0.item, $1.item) }
        if !secured.isEmpty {
            var sec = GroupState(id: Self.securityGroupID, title: "Security fixes", count: secured.count, rows: secured.map(\.row))
            sec.isSecurity = true
            groups.append(sec)
        }
        for g in UpdateGroup.allCases {
            let rows = runItems.filter { !$0.item.needsPassword && !$0.item.isSecurityFix && $0.item.source.group == g }
            if rows.isEmpty { continue }
            groups.append(GroupState(id: String(g.rawValue), title: g.title, count: rows.count, rows: rows.map { rowState($0, prefixed: false) }))
        }
        let pw = runItems.filter { $0.item.needsPassword }
        if !pw.isEmpty {
            groups.append(GroupState(id: "password", title: "Needs password (runs last)", count: pw.count, rows: pw.map { rowState($0, prefixed: true) }))
        }
        s.groups = groups
        s.footer = isRunning ? .stop(requested: stopRequested) : .done
    }

    // MARK: New Bumpbar version (D-012)

    /// The release to announce: strictly newer than the running version and not the one the user hid.
    public var availableRelease: LatestRelease? {
        guard let r = latestRelease, r.version != dismissedUpdateVersion,
              VersionPolicy.isNewerRelease(current: appVersion, latest: r.version) else { return nil }
        return r
    }

    /// Hides the banner for the shown version; a newer release shows it again.
    public func dismissUpdate() {
        guard let r = availableRelease else { return }
        dismissedUpdateVersion = r.version
        defaults.set(r.version, forKey: Keys.dismissedAppUpdate)
    }

    /// Opens the release page in the browser (validated again here: only Bumpbar release pages are ever opened).
    public func downloadUpdate() {
        guard let r = availableRelease, ReleaseCheck.isTrustedPageURL(r.pageURL) else { return }
        system.openURL(r.pageURL)
    }

    /// Starts the lookup next to a check; never awaited by the check. A failed lookup keeps the last known release.
    private func startReleaseLookup() {
        guard let releaseFetcher else { return }
        releaseTask?.cancel()
        releaseTask = Task { [weak self] in
            let found = await releaseFetcher.fetchLatest()
            guard !Task.isCancelled, let found else { return }
            self?.latestRelease = found
        }
    }

    /// Waits for the lookup started by the last check (tests).
    func waitForReleaseLookup() async { await releaseTask?.value }

    // MARK: Actions

    /// Runs the checks for every enabled source. Ignored while a check or an update runs.
    public func checkNow() async {
        guard !isChecking, !isRunning else { return }
        guard await runner.beginCheck() else { return }
        isChecking = true
        startCheckTicker()
        startReleaseLookup()
        let previous = results.isEmpty && lastChecked == nil ? nil : Array(results.values)
        let targets = CheckTarget.allCases.filter { enabledTargets.contains($0) }
        var fresh = await checker.checkAll(targets) { [weak self] target in await self?.checkStarted(target, of: targets) }
        // Advisories are looked up after the sources, inside the same check; a failed lookup never fails a source.
        if let advisoryLookup {
            isLookingUpAdvisories = true
            fresh = await advisoryLookup.enrich(fresh, previous: Array(results.values))
            isLookingUpAdvisories = false
        }
        for r in fresh { results[r.target] = r }
        // A failed source still counts as a finished check: the 1 h window of `popoverOpened` restarts either way.
        lastChecked = now()
        runNote = nil
        isChecking = false
        checkProgress = nil
        checkTickTask?.cancel(); checkTickTask = nil
        await runner.endCheck()
        persistResults()
        notifyNewItems(previous: previous, fresh: fresh)
        if schedulingStarted { armTimer() }
    }

    private func checkStarted(_ target: CheckTarget, of targets: [CheckTarget]) {
        guard isChecking, let i = targets.firstIndex(of: target) else { return }
        let name = SourceToggle.allCases.first { $0.target == target }?.progressName ?? target.rawValue
        checkProgress = CheckProgress(name: name, index: i + 1, total: targets.count, startedAt: now())
    }

    private func startCheckTicker() {
        checkTickTask?.cancel()
        let stream = ticker()
        checkTickTask = Task { @MainActor [weak self] in
            for await _ in stream {
                guard let self, self.isChecking else { return }
                self.checkTicks += 1
            }
        }
    }

    // MARK: Stale results when the popover opens

    /// True when the last check is older than an hour, was never made, or lies in the future (the clock moved back).
    public var resultsAreStale: Bool {
        guard let last = lastChecked else { return true }
        let age = now().timeIntervalSince(last)
        return age < 0 || age > Self.staleAfter
    }
    public static let staleAfter: TimeInterval = 3600

    /// The popover window was shown (every open, not only the first). Starts one check when the results are stale.
    /// Never during an update run or a check; many rapid opens start exactly one; closing the popover does not cancel it.
    public func popoverOpened() {
        // Visible with `log stream --predicate 'subsystem == "com.local.bumpbar"' --level debug` (QA of the open signal).
        Logger(subsystem: "com.local.bumpbar", category: "popover").debug("popover opened; stale=\(self.resultsAreStale) auto=\(self.autoCheckOnOpen)")
        guard autoCheckOnOpen, autoCheckTask == nil, !isChecking, !isRunning, resultsAreStale else { return }
        autoCheckTask = Task { @MainActor [weak self] in
            await self?.checkNow()
            self?.autoCheckTask = nil
        }
    }

    /// Waits for the check started by `popoverOpened` (tests).
    func waitForAutoCheck() async { await autoCheckTask?.value }

    private func persistResults() {
        resultsStore?.save(StoredResults(checkedAt: lastChecked, results: CheckTarget.allCases.compactMap { results[$0] }))
    }

    private func notifyNewItems(previous: [SourceResult]?, fresh: [SourceResult]) {
        guard notifyOnNew, let notifier else { return }
        let new = NewItems.diff(previous: previous, current: fresh)
        if let s = NewItems.securityMessage(newItems: new, current: fresh, notified: notifiedAdvisoryKeys) {
            notifier.post(title: s.title, body: s.body)
            notifiedAdvisoryKeys.formUnion(s.notifiedKeys)
            notifiedStore?.save(notifiedAdvisoryKeys)
        } else if let m = NewItems.message(for: new) {
            notifier.post(title: m.title, body: m.body)
        }
    }

    // MARK: Launch, schedule, wake

    /// Loads the last results and turns items a killed run left unfinished into Interrupted. Call once at launch.
    public func restoreAtLaunch() {
        if let stored = resultsStore?.load() {
            setResults(stored.results, checkedAt: stored.checkedAt)
        }
        if let interrupted = runStateStore?.recoverInterrupted(), !interrupted.isEmpty {
            restoreRun(items: interrupted, running: false)
            runNote = "Last run was interrupted"
            for st in interrupted { loadTail(st) }
        }
    }

    /// Starts the daily timer and checks right away when a scheduled run was missed (app was not running).
    public func startScheduling() async {
        schedulingStarted = true
        armTimer()
        // The known release is not persisted: look it up at launch unless the catch-up check below does it.
        if !checkIsMissed { startReleaseLookup() }
        await checkIfMissed()
    }

    /// Next run from the core schedule math; the timer is recomputed after every check, wake and time change.
    public func armTimer() {
        scheduleTimer?.invalidate()
        let next = Schedule.nextRun(after: now(), at: dailyTime, calendar: calendar)
        nextScheduledRun = next
        // Relative to the model's clock, not an absolute date: with an injected clock an absolute date can already
        // be in the real past and fire at once (and re-arm in a loop).
        let timer = Timer(timeInterval: max(0, next.timeIntervalSince(now())), repeats: false) { [weak self] _ in
            Task { @MainActor in await self?.scheduledRunFired() }
        }
        RunLoop.main.add(timer, forMode: .common)
        scheduleTimer = timer
    }

    /// The daily timer fired.
    public func scheduledRunFired() async {
        await checkNow()
        if schedulingStarted { armTimer() }
    }

    /// True when the last check is older than the latest scheduled time that already passed.
    public var checkIsMissed: Bool {
        Schedule.isRunMissed(lastRun: lastChecked, now: now(), scheduled: dailyTime, calendar: calendar)
    }

    private func checkIfMissed() async {
        if checkIsMissed { await checkNow() }
    }

    /// `NSWorkspace.didWakeNotification`: timers do not advance during sleep, so recompute and catch up.
    public func handleWake() async {
        if schedulingStarted { armTimer() }
        guard checkIsMissed else { return }
        if wakeDelay > 0 { try? await Task.sleep(for: .seconds(wakeDelay)) }
        await checkIfMissed()
    }

    // MARK: Login item

    public func refreshLoginStatus() {
        guard let loginItem else { return }
        loginStatus = loginItem.status
        openAtLogin = loginStatus == .enabled
    }

    public func setOpenAtLogin(_ on: Bool) {
        guard let loginItem else { openAtLogin = on; return }
        loginError = nil
        do {
            if on { try loginItem.register() } else { try loginItem.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        refreshLoginStatus()
        if on && loginStatus == .requiresApproval { loginItem.openLoginItemsSettings() }
    }

    /// Short note beside the toggle when the system needs the owner's approval or the call failed.
    public var loginHint: String? {
        if loginStatus == .requiresApproval { return "(approve in System Settings > Login Items)" }
        if loginError != nil { return "(could not change)" }
        return nil
    }

    // MARK: Quit

    /// Gear menu "Quit Bumpbar" (D-009). While a run is active the owner must confirm.
    public func requestQuit() {
        if QuitPolicy.decide(isRunning: isRunning) == .confirm, !confirmQuitDuringRun() { return }
        beforeTerminate()
        terminateApp()
    }

    /// Shows a run that is not driven by this model (state restored at launch, previews, tests).
    public func restoreRun(items: [ItemRunState], running: Bool, stopRequested: Bool = false, logTails: [String: String] = [:]) {
        runItems = items; isRunning = running; self.stopRequested = stopRequested; self.logTails = logTails; runFinished = !running
    }

    /// Replaces the check results (tests, restored state at launch).
    public func setResults(_ list: [SourceResult], checkedAt: Date? = nil) {
        results = Dictionary(uniqueKeysWithValues: list.map { ($0.target, $0) })
        if let checkedAt { lastChecked = checkedAt }
    }

    public func item(id: String) -> UpdateItem? { allItems.first { $0.id == id } ?? runItems.first { $0.item.id == id }?.item }

    public func update(itemID: String) async {
        guard let item = item(id: itemID), Self.canRunAlone(item) else { return }
        await start([item])
    }

    /// Items with their own Update button: safe ones and major npm/pnpm ones (D-013). macOS items never run.
    static func canRunAlone(_ item: UpdateItem) -> Bool {
        item.source != .macOS && (item.notifyOnly == nil || item.notifyOnly == .major)
    }

    public func updateGroup(_ id: String) async {
        guard let raw = Int(id), let g = UpdateGroup(rawValue: raw) else { return }
        // What you see is what runs: rows that moved to "Security fixes" are not part of the source group.
        await start(RunPlanner.updateAll(allItems.filter { $0.source.group == g && !$0.isSecurityFix }))
    }

    public func updateAll() async { await start(RunPlanner.updateAll(allItems)) }

    private func start(_ items: [UpdateItem]) async {
        guard !items.isEmpty, !isRunning, !isChecking else { return }
        openDetailsID = nil
        isRunning = true; runFinished = false; stopRequested = false; runNote = nil
        runItems = RunPlanner.plan(items).map { ItemRunState(item: $0) }
        logTails = [:]
        let stream = await runner.events()
        let consumer = Task { @MainActor [weak self] in
            for await event in stream { self?.handle(event) }
        }
        let summary = await runner.run(items: items)
        consumer.cancel()
        if let summary { finish(summary) } else { isRunning = false; runItems = [] }
    }

    private func handle(_ event: RunEvent) {
        switch event {
        case .runStarted(let items): runItems = items
        case .itemChanged(let st):
            if let i = runItems.firstIndex(where: { $0.id == st.id }) { runItems[i] = st }
            if followRetriedItem, st.id == viewedLog?.itemID, let path = st.logPath { reloadViewedLog(path: path) }
            if case .failed = st.status { loadTail(st) }
        case .runFinished: break
        }
    }

    private func finish(_ summary: RunSummary) {
        runItems = summary.items
        for st in summary.items { if case .failed = st.status { loadTail(st) } }
        // Done items are no longer outdated.
        let doneIDs = Set(summary.items.filter { $0.status == .done }.map(\.id))
        for (t, r) in results {
            results[t] = SourceResult(target: r.target, status: r.status, items: r.items.filter { !doneIDs.contains($0.id) }, issues: r.issues)
        }
        let done = doneIDs.count
        let failed = summary.items.filter { if case .failed = $0.status { true } else { false } }.count
        let skipped = summary.items.filter { if case .skipped = $0.status { true } else { false } }.count
        var parts = ["\(done) done"]
        if failed > 0 { parts.append("\(failed) failed") }
        if skipped > 0 { parts.append("\(skipped) skipped") }
        runNote = parts.joined(separator: " · ") + (summary.stopped ? " · stopped" : "")
        isRunning = false; stopRequested = false; runFinished = true
        reloadViewedLog(path: followRetriedItem ? summary.items.first { $0.id == viewedLog?.itemID }?.logPath : nil)
        persistResults()
    }

    private func loadTail(_ st: ItemRunState) {
        guard let path = st.logPath, let text = logReader.read(path: path), let c = LogParser.parse(text) else { return }
        let errors = c.lines.filter { $0.kind == .error }.suffix(3).map(\.text)
        let tail = errors.isEmpty ? c.lines.suffix(3).map(\.text) : Array(errors)
        logTails[st.id] = tail.joined(separator: "\n")
    }

    public func stopAfterCurrent() async {
        guard isRunning, !stopRequested else { return }
        stopRequested = true
        await runner.stopAfterCurrent()
    }

    /// Leaves the finished run and shows the list again.
    public func dismissRun() {
        guard !isRunning else { return }
        runItems = []; runFinished = false; runNote = nil; logTails = [:]
    }

    // MARK: Log window

    public func viewLog(itemID: String) {
        guard let st = runItems.first(where: { $0.id == itemID }), let path = st.logPath,
              let text = logReader.read(path: path),
              let content = LogParser.parse(text, itemID: itemID, path: path, modified: logReader.modificationDate(path: path)) else { return }
        previousAttempt = nil; followRetriedItem = false
        viewedLog = content
        if content.outcome == .running { followViewedLog() }
    }

    public func closeLog() { viewedLog = nil; previousAttempt = nil; followRetriedItem = false }

    /// What the log window's footer shows for the viewed attempt (frame 12). A Done attempt has nothing to retry; while a
    /// run or a check is in progress Retry is shown disabled with a reason, instead of doing nothing.
    public var logRetry: LogRetryState {
        guard let v = viewedLog else { return .hidden(previous: nil) }
        switch v.outcome {
        case .running: return .running
        case .done: return .hidden(previous: previousAttempt)
        default: return isBusy ? .blocked : .available
        }
    }

    /// Re-reads the viewed log (from `path`, default its own) and keeps following it while the attempt runs.
    private func reloadViewedLog(path: String? = nil) {
        guard let v = viewedLog, let id = v.itemID, let p = path ?? v.logPath,
              let text = logReader.read(path: p),
              let c = LogParser.parse(text, itemID: id, path: p, modified: logReader.modificationDate(path: p)) else { return }
        if c != v { viewedLog = c }
        if c.outcome == .running { followViewedLog() }
    }

    private func followViewedLog() {
        guard logFollowTask == nil else { return }
        logFollowTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.logPollInterval else { return }
                try? await Task.sleep(for: .seconds(interval))
                guard let self else { return }
                // A stale "running" file of an earlier session (no run active) is not followed forever.
                guard self.isRunning, self.viewedLog?.outcome == .running else { break }
                self.reloadViewedLog()
            }
            self?.logFollowTask = nil
        }
    }

    public func copyLog() {
        guard let v = viewedLog else { return }
        system.copyToPasteboard(v.fullText)
        showCopied(.log)
    }
    public func copyLogCommand() {
        guard let v = viewedLog else { return }
        system.copyToPasteboard(v.command)
        showCopied(.logCommand)
    }
    private enum CopyTarget: Hashable { case item, log, logCommand }
    /// Shows the "Copied" feedback for 1.5 s; a second copy of the same target restarts the time, another target replaces it.
    private func showCopied(_ target: CopyTarget, itemID: String? = nil) {
        switch target {
        case .item: copiedItemID = itemID
        case .log: copiedLogButton = .log
        case .logCommand: copiedLogButton = .command
        }
        copyTasks[target]?.cancel()
        let seconds = Self.copyFeedbackSeconds
        copyTasks[target] = Task { @MainActor [weak self, pause] in
            await pause(seconds)
            guard !Task.isCancelled, let self else { return }
            switch target {
            case .item: if self.copiedItemID == itemID { self.copiedItemID = nil }
            case .log: if self.copiedLogButton == .log { self.copiedLogButton = nil }
            case .logCommand: if self.copiedLogButton == .command { self.copiedLogButton = nil }
            }
            self.copyTasks[target] = nil
        }
    }
    public func revealLog() { if let p = viewedLog?.logPath { system.revealInFinder(p) } }
    /// Retry in the log window: the window switches to the new attempt at once (running, no output yet) and follows it
    /// until it ends. Does nothing while a run or check is in progress (the footer shows that: `logRetry == .blocked`).
    public func retryViewedItem() async {
        guard let before = viewedLog, let id = before.itemID, logRetry == .available,
              let item = item(id: id), Self.canRunAlone(item) else { return }
        previousAttempt = before.shortResult
        followRetriedItem = true
        viewedLog = before.startingRetry(at: now())
        followViewedLog()
        await update(itemID: id)
        // The run never started (the runner was busy): back to the attempt that was shown.
        if viewedLog?.logPath == nil, viewedLog?.outcome == .running { viewedLog = before; previousAttempt = nil; followRetriedItem = false }
    }

    // MARK: Other actions

    public func copyCommand(itemID: String) {
        guard let item = item(id: itemID), let cmd = try? UpdateCommandBuilder.command(for: item, allowNotifyOnly: true) else { return }
        system.copyToPasteboard(cmd.displayString)
        showCopied(.item, itemID: itemID)
    }
    public func openAppStore() { system.openAppStore() }
    public func openSoftwareUpdate() { system.openSoftwareUpdate() }
    public func openLogsFolder() { system.openFolder("~/Library/Logs/Bumpbar/") }

    public func toggleGroup(_ id: String) {
        guard showsFilter, let raw = Int(id), let g = UpdateGroup(rawValue: raw) else { return }
        if collapsedGroups.contains(g) { collapsedGroups.remove(g) } else { collapsedGroups.insert(g) }
    }
    public func showMore(_ id: String) { if let g = group(id) { expandedMore.insert(g) } }
    public func toggleMajor(_ id: String) {
        guard let g = group(id) else { return }
        if expandedMajor.contains(g) { expandedMajor.remove(g) } else { expandedMajor.insert(g) }
    }
    private func group(_ id: String) -> UpdateGroup? { Int(id).flatMap(UpdateGroup.init(rawValue:)) }

    /// Actions for `PopoverView`; `openSettings` is supplied by the scene (it needs `openWindow`).
    public func actions(openSettings: @escaping @Sendable @MainActor () -> Void = {}, openLog: @escaping @Sendable @MainActor () -> Void = {}) -> PopoverActions {
        var a = PopoverActions()
        a.checkNow = { [weak self] in Task { await self?.checkNow() } }
        a.openSettings = openSettings
        a.quit = { [weak self] in self?.requestQuit() }
        a.updateItem = { [weak self] id in Task { await self?.update(itemID: id) } }
        a.updateGroup = { [weak self] id in Task { await self?.updateGroup(id) } }
        a.updateAll = { [weak self] in Task { await self?.updateAll() } }
        a.stop = { [weak self] in Task { await self?.stopAfterCurrent() } }
        a.viewLog = { [weak self] id in
            self?.viewLog(itemID: id)
            if self?.viewedLog != nil { openLog() }
        }
        a.copyCommand = { [weak self] id in self?.copyCommand(itemID: id) }
        a.openAppStore = { [weak self] in self?.openAppStore() }
        a.openSoftwareUpdate = { [weak self] in self?.openSoftwareUpdate() }
        a.toggleGroup = { [weak self] id in self?.toggleGroup(id) }
        a.showMore = { [weak self] id in self?.showMore(id) }
        a.toggleMajor = { [weak self] id in self?.toggleMajor(id) }
        a.toggleDetails = { [weak self] id in self?.toggleSecurityDetails(id) }
        a.openAdvisory = { [weak self] item, advisory in self?.openAdvisory(itemID: item, advisoryID: advisory) }
        a.openAppleSecurityReleases = { [weak self] in self?.openAppleSecurityReleases() }
        a.setFilter = { [weak self] t in self?.filterText = t }
        a.dismissRun = { [weak self] in self?.dismissRun() }
        a.downloadUpdate = { [weak self] in self?.downloadUpdate() }
        a.dismissUpdate = { [weak self] in self?.dismissUpdate() }
        return a
    }
}

// MARK: - QA hooks (`--qa-open`; see QAOpen)

extension AppModel {
    func qaResetViews() { expandedMore = []; expandedMajor = []; latestRelease = nil; openDetailsID = nil }
    /// QA only: pretends the running app is `running` and `release` is the latest GitHub release.
    func qaShowRelease(_ release: LatestRelease, running: String) {
        appVersion = running; dismissedUpdateVersion = nil; latestRelease = release
    }
    /// QA only: shows a check in progress (frame 14) without checking anything; the ticker keeps the seconds moving.
    func qaShowCheck(source: SourceToggle, index: Int, total: Int, elapsed: TimeInterval) {
        isChecking = true
        checkProgress = CheckProgress(name: source.progressName, index: index, total: total, startedAt: now().addingTimeInterval(-elapsed))
        startCheckTicker()
    }
    func qaStopCheck() { isChecking = false; checkProgress = nil; checkTickTask?.cancel(); checkTickTask = nil }
    func qaSetRunNote(_ note: String?) { runNote = note }
    func qaSetViewedLog(_ content: LogContent?, previous: String? = nil) { viewedLog = content; previousAttempt = previous }
}
