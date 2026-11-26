import Foundation
import Observation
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
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored public let currentMacOSVersion: String
    /// Hooks for the app shell (notifications, persistence): task 5.
    @ObservationIgnored public var onCheckFinished: (@MainActor ([SourceResult]) -> Void)?
    @ObservationIgnored private var runTask: Task<Void, Never>?

    // MARK: Check results
    public private(set) var results: [CheckTarget: SourceResult] = [:]
    public private(set) var lastChecked: Date?
    public private(set) var isChecking = false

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
    public private(set) var expandedMore: Set<UpdateGroup> = []
    public private(set) var expandedMajor: Set<UpdateGroup> = []

    // MARK: Settings (UserDefaults-backed)
    public var openAtLogin: Bool { didSet { defaults.set(openAtLogin, forKey: Keys.openAtLogin) } }
    public var notifyOnNew: Bool { didSet { defaults.set(notifyOnNew, forKey: Keys.notify) } }
    public var dailyTime: DailyTime {
        didSet { defaults.set(dailyTime.hour, forKey: Keys.hour); defaults.set(dailyTime.minute, forKey: Keys.minute) }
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
    }

    public init(
        checker: any Checking, runner: any Updating,
        system: any SystemActions = WorkspaceSystemActions(), logReader: any LogReading = FileLogReader(),
        defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = .current,
        currentMacOSVersion: String = {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        }()
    ) {
        self.checker = checker; self.runner = runner; self.system = system; self.logReader = logReader
        self.defaults = defaults; self.now = now; self.calendar = calendar; self.currentMacOSVersion = currentMacOSVersion
        openAtLogin = defaults.object(forKey: Keys.openAtLogin) as? Bool ?? false
        notifyOnNew = defaults.object(forKey: Keys.notify) as? Bool ?? true
        dailyTime = DailyTime(hour: defaults.object(forKey: Keys.hour) as? Int ?? 9, minute: defaults.object(forKey: Keys.minute) as? Int ?? 0)
        disabledSources = Set((defaults.stringArray(forKey: Keys.disabledSources) ?? []).compactMap(SourceToggle.init(rawValue:)))
        collapsedGroups = Set((defaults.array(forKey: Keys.collapsed) as? [Int] ?? []).compactMap(UpdateGroup.init(rawValue:)))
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
        if passwordCount > 0 { parts.append("\(passwordCount) ask for password") }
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
        if isRunning || !runItems.isEmpty {
            buildRunState(&s)
            return s
        }
        s.title = switch totalCount { case 0: "No updates"; case 1: "1 update available"; default: "\(totalCount) updates available" }
        if isChecking { s.subtitle = "Checking…" }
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
        let majorBump = item.notifyOnly == .major || (item.notifyOnly == .macOS && version(item).map { VersionPolicy.isMajorBump(from: $0, to: item.latestVersion) } == true)
        if majorBump { t.append(.major) }
        if item.restartRequired { t.append(.restart) }
        return t
    }

    private func row(_ item: UpdateItem) -> RowState {
        let trailing: RowTrailing = switch item.notifyOnly {
        case .major: .copyCommand
        case .macOS: .openSoftwareUpdate
        case nil: .update
        }
        return RowState(id: item.id, name: item.displayName, from: version(item), to: item.latestVersion,
                        tags: tags(for: item), trailing: trailing)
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
        for g in UpdateGroup.allCases {
            let all = items.filter { $0.source.group == g }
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
            if !many {
                state.rows = shown.map(row)
            } else {
                state.collapsed = filtering ? false : collapsedGroups.contains(g)
                if state.collapsed == false {
                    let inline = shown.filter { $0.notifyOnly != .major }
                    let majors = shown.filter { $0.notifyOnly == .major }
                    let limit = filtering || expandedMore.contains(g) ? inline.count : Self.maxSafeVisible
                    let safe = inline.filter { $0.notifyOnly == nil }
                    var visible: [UpdateItem] = []
                    var safeSeen = 0
                    var hidden: [UpdateItem] = []
                    for item in inline {
                        if item.notifyOnly == nil {
                            if safeSeen < limit { visible.append(item) } else { hidden.append(item) }
                            safeSeen += 1
                        } else { visible.append(item) }
                    }
                    _ = safe
                    state.rows = visible.map(row)
                    if !hidden.isEmpty {
                        let names = hidden.prefix(Self.sampleNames).map(\.displayName).joined(separator: ", ")
                        state.more = MoreState(count: hidden.count, sample: names + (hidden.count >= Self.sampleNames ? "…" : ""))
                    }
                    if !majors.isEmpty {
                        let open = filtering || expandedMajor.contains(g)
                        state.major = MajorState(count: majors.count, expanded: open, rows: open ? majors.map(row) : [])
                    }
                }
            }
            groups.append(state)
        }
        return groups
    }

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
            r.sourcePrefix = prefixed ? st.item.source.group.title : nil
            r.trailing = .status(status, canViewLog: canLog)
            r.logTail = logTails[st.item.id]
            return r
        }
        var groups: [GroupState] = []
        for g in UpdateGroup.allCases {
            let rows = runItems.filter { !$0.item.needsPassword && $0.item.source.group == g }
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

    // MARK: Actions

    /// Runs the checks for every enabled source. Ignored while a check or an update runs.
    public func checkNow() async {
        guard !isChecking, !isRunning else { return }
        guard await runner.beginCheck() else { return }
        isChecking = true
        let fresh = await checker.checkAll(enabledTargets)
        for r in fresh { results[r.target] = r }
        lastChecked = now()
        runNote = nil
        isChecking = false
        await runner.endCheck()
        onCheckFinished?(fresh)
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
        guard let item = item(id: itemID), item.notifyOnly == nil else { return }
        await start([item])
    }

    public func updateGroup(_ id: String) async {
        guard let raw = Int(id), let g = UpdateGroup(rawValue: raw) else { return }
        await start(RunPlanner.updateAll(allItems.filter { $0.source.group == g }))
    }

    public func updateAll() async { await start(RunPlanner.updateAll(allItems)) }

    private func start(_ items: [UpdateItem]) async {
        guard !items.isEmpty, !isRunning, !isChecking else { return }
        isRunning = true; runFinished = false; stopRequested = false; runNote = nil
        runItems = RunPlanner.updateAll(items).map { ItemRunState(item: $0) }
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
        viewedLog = content
    }

    public func closeLog() { viewedLog = nil }

    public func copyLog() { if let v = viewedLog { system.copyToPasteboard(v.fullText) } }
    public func copyLogCommand() { if let v = viewedLog { system.copyToPasteboard(v.command) } }
    public func revealLog() { if let p = viewedLog?.logPath { system.revealInFinder(p) } }
    public func retryViewedItem() async {
        guard let id = viewedLog?.itemID else { return }
        await update(itemID: id)
    }

    // MARK: Other actions

    public func copyCommand(itemID: String) {
        guard let item = item(id: itemID), let cmd = try? UpdateCommandBuilder.command(for: item, allowNotifyOnly: true) else { return }
        system.copyToPasteboard(cmd.displayString)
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
        a.setFilter = { [weak self] t in self?.filterText = t }
        a.dismissRun = { [weak self] in self?.dismissRun() }
        return a
    }
}
