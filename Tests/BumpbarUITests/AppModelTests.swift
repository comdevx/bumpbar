import Testing
import Foundation
import BumpbarCore
@testable import BumpbarUI

@MainActor
struct AppModelTests {
    func makeModel(_ results: [SourceResult], defaults: UserDefaults = isolatedDefaults(),
                   checker: StubChecker? = nil, updater: StubUpdater = StubUpdater(), system: StubSystem = StubSystem(),
                   logs: StubLogReader = StubLogReader()) -> AppModel {
        let m = AppModel(checker: checker ?? StubChecker(results), runner: updater, system: system, logReader: logs,
                         defaults: defaults, now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar, currentMacOSVersion: "26.6.2")
        m.setResults(results, checkedAt: Fixtures.date(9, 0))
        return m
    }

    // MARK: Counts and footer

    @Test func updateAllExcludesNotifyOnlyAndCountsPasswordItems() {
        let m = makeModel(Fixtures.populatedResults)
        #expect(m.totalCount == 14)
        #expect(m.updateAllCount == 9)
        #expect(m.passwordCount == 3)
        #expect(m.skippedCount == 5)
        #expect(m.footerNote == "3 ask for password · 5 skipped")
        #expect(m.popoverState.footer == .updateAll(count: 9, note: "3 ask for password · 5 skipped"))
        #expect(m.popoverState.title == "14 updates available")
    }

    @Test func footerNoteOmitsZeroParts() {
        let m = makeModel([target(.npm, [Fixtures.firebase])])
        #expect(m.footerNote == nil)
        let only = makeModel([target(.npm, [Fixtures.npmMajor])])
        #expect(only.footerNote == "1 skipped")
        #expect(only.popoverState.footer == .updateAll(count: 0, note: "1 skipped"))
    }

    @Test func emptyAndSingularTitles() {
        let m = makeModel([])
        #expect(m.popoverState.mode == .empty)
        #expect(m.popoverState.title == "No updates")
        #expect(m.popoverState.emptySources == "Homebrew · App Store · npm · pnpm · Rust · uv · macOS")
        #expect(makeModel([target(.npm, [Fixtures.firebase])]).popoverState.title == "1 update available")
    }

    @Test func subtitleShowsLastAndNextCheck() {
        let m = makeModel(Fixtures.populatedResults)
        #expect(m.popoverState.subtitle == "Last checked today 09:00 · next tomorrow 09:00")
        let fresh = AppModel(checker: StubChecker(), runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                             defaults: isolatedDefaults(), now: { Fixtures.date(8, 0) }, calendar: Fixtures.calendar)
        #expect(fresh.popoverState.subtitle == "Not checked yet · next today 09:00")
    }

    // MARK: Many updates

    func npmItems(safe: Int, major: Int = 0) -> [UpdateItem] {
        (1...max(safe, 1)).prefix(safe).map { item(.npm, "tool\($0)", "1.0.0", "1.1.0") }
        + (0..<major).map { item(.npm, "major\($0)", "1.0.0", "2.0.0", notify: .major) }
    }

    @Test func filterAppearsAboveFifteenItems() {
        let fifteen = makeModel([target(.npm, npmItems(safe: 15))])
        #expect(!fifteen.showsFilter)
        #expect(fifteen.popoverState.filterPlaceholder == nil)
        let sixteen = makeModel([target(.npm, npmItems(safe: 16))])
        #expect(sixteen.showsFilter)
        #expect(sixteen.popoverState.filterPlaceholder == "Filter 16 updates")
    }

    @Test func groupShowsFiveSafeItemsThenShowMore() {
        let m = makeModel([target(.npm, npmItems(safe: 17))])
        let g = m.popoverState.groups[0]
        #expect(g.rows.count == 5)
        #expect(g.more == MoreState(count: 12, sample: "tool6, tool7, tool8, tool9…"))
        #expect(g.link == .updateGroup("Update group (17)"))
        m.showMore(g.id)
        let expanded = m.popoverState.groups[0]
        #expect(expanded.rows.count == 17)
        #expect(expanded.more == nil)
    }

    /// Changed by D-013 (task 14): majors used to sit inline in short lists with a "Copy command" button; they now live
    /// in the collapsed "N major updates" row of every list, and the rows inside it have copy icon + Update.
    @Test func fewItemsHaveNoShowMoreAndMajorsSitInTheCollapsedRow() {
        let m = makeModel(Fixtures.populatedResults)
        let npm = m.popoverState.groups.first { $0.title == "npm global" }!
        #expect(npm.rows.count == 3 && npm.rows.allSatisfy { $0.trailing == .update })
        #expect(npm.more == nil && npm.collapsed == nil)
        #expect(npm.count == 5)
        #expect(npm.major == MajorState(count: 2, expanded: false, rows: []))
        m.toggleMajor(npm.id)
        let open = m.popoverState.groups.first { $0.title == "npm global" }?.major
        #expect(open?.rows.map(\.name) == ["npm", "@nestjs/cli"])
        #expect(open?.rows.allSatisfy { $0.tags == [.major] && $0.trailing == .copyAndUpdate } == true)
    }

    @Test func majorItemsCollapseIntoOneRowInLongLists() {
        let m = makeModel([target(.npm, npmItems(safe: 8, major: 10))])
        let g = m.popoverState.groups[0]
        #expect(g.major == MajorState(count: 10, expanded: false, rows: []))
        #expect(g.rows.allSatisfy { $0.trailing == .update })
        m.toggleMajor(g.id)
        let open = m.popoverState.groups[0].major!
        #expect(open.expanded && open.rows.count == 10)
        #expect(open.rows.allSatisfy { $0.trailing == .copyAndUpdate })
    }

    @Test func collapsedStatePersists() {
        let defaults = isolatedDefaults()
        let results = [target(.homebrew, (1...9).map { item(.homebrewFormula, "f\($0)", "1", "2") }), target(.npm, npmItems(safe: 9))]
        let m = makeModel(results, defaults: defaults)
        let hbID = String(UpdateGroup.homebrew.rawValue)
        #expect(m.popoverState.groups[0].collapsed == false)
        m.toggleGroup(hbID)
        #expect(m.popoverState.groups[0].collapsed == true)
        #expect(m.popoverState.groups[0].rows.isEmpty)
        let again = makeModel(results, defaults: defaults)
        #expect(again.popoverState.groups[0].collapsed == true)
        again.toggleGroup(hbID)
        #expect(makeModel(results, defaults: defaults).popoverState.groups[0].collapsed == false)
    }

    @Test func shortListsCannotBeCollapsed() {
        let m = makeModel(Fixtures.populatedResults)
        m.toggleGroup(String(UpdateGroup.homebrew.rawValue))
        #expect(m.collapsedGroups.isEmpty)
    }

    @Test func manyFixtureMatchesMockupNumbers() {
        let s = Fixtures.many()
        #expect(s.title == "37 updates available")
        #expect(s.footer == .updateAll(count: 24, note: "2 ask for password · 13 skipped"))
        let npm = s.groups.first { $0.title == "npm global" }!
        #expect(npm.count == 22 && npm.rows.count == 5)
        #expect(npm.more?.count == 7 && npm.more?.sample == "depcheck, nodemon, serve, yarn…")
        #expect(npm.major?.count == 10)
        #expect(npm.link == .updateGroup("Update group (12)"))
        #expect(s.groups.filter { $0.collapsed == true }.count == 5)
    }

    @Test func filterNarrowsItemsAndDropsEmptyGroups() {
        let m = makeModel(Fixtures.populatedResults + [target(.uv, npmItems(safe: 3).map { item(.uv, $0.name, "1", "2") })])
        m.filterText = "play"
        // 17 items: filter is active; only the playwright items remain.
        let titles = m.popoverState.groups.map(\.title)
        #expect(titles == ["npm global"])
        #expect(m.popoverState.groups[0].rows.map(\.name) == ["@playwright/mcp", "playwright"])
    }

    // MARK: Icon

    @Test func iconBadgeCapsAt99Plus() {
        #expect(MenuBarIconState.badgeText(for: 0) == nil)
        #expect(MenuBarIconState.badgeText(for: 14) == "14")
        #expect(MenuBarIconState.badgeText(for: 37) == "37")
        #expect(MenuBarIconState.badgeText(for: 99) == "99")
        #expect(MenuBarIconState.badgeText(for: 100) == "99+")
        #expect(MenuBarIconState.badgeText(for: 1234) == "99+")
        let m = makeModel(Fixtures.populatedResults)
        #expect(m.iconState == .count(14) && m.iconBadge == "14")
        #expect(makeModel([]).iconState == .none)
        let big = makeModel([target(.npm, npmItems(safe: 120))])
        #expect(big.iconBadge == "99+")
    }

    // MARK: Settings

    @Test func settingsPersistInUserDefaults() {
        let d = isolatedDefaults()
        let m = makeModel([], defaults: d)
        #expect(!m.openAtLogin && m.notifyOnNew && m.dailyTime == DailyTime(hour: 9, minute: 0))
        m.openAtLogin = true; m.notifyOnNew = false; m.dailyTime = DailyTime(hour: 7, minute: 30)
        m.setEnabled(.pnpm, false)
        let again = makeModel([], defaults: d)
        #expect(again.openAtLogin && !again.notifyOnNew)
        #expect(again.dailyTime == DailyTime(hour: 7, minute: 30))
        #expect(!again.isEnabled(.pnpm) && again.isEnabled(.npm))
        #expect(!again.enabledTargets.contains(.pnpm))
    }

    @Test func disabledSourceIsHiddenFromListAndCounts() {
        let m = makeModel(Fixtures.populatedResults)
        m.setEnabled(.npm, false)
        #expect(m.totalCount == 9)
        #expect(!m.popoverState.groups.contains { $0.title == "npm global" })
        #expect(!m.popoverState.emptySources.contains("npm"))
    }

    // MARK: Check

    @Test func checkNowChecksEnabledSourcesAndStoresResults() async {
        let checker = StubChecker(Fixtures.populatedResults)
        let m = makeModel([], checker: checker)
        m.setEnabled(.macOS, false)
        await m.checkNow()
        #expect(checker.requested.last?.contains(.macOS) == false)
        #expect(checker.requested.last?.count == 6)
        #expect(m.totalCount == 12)
        #expect(m.lastChecked != nil && !m.isChecking)
    }

    @Test func checkIsIgnoredWhileRunnerIsBusy() async {
        let updater = StubUpdater(); updater.busy = true
        let checker = StubChecker(Fixtures.populatedResults)
        let m = makeModel([], checker: checker, updater: updater)
        await m.checkNow()
        #expect(checker.requested.isEmpty && m.totalCount == 0)
    }

    // MARK: Update flows

    @Test func updateAllRunsOnlyRunnableItemsPasswordLast() async {
        let updater = StubUpdater()
        let m = makeModel(Fixtures.populatedResults, updater: updater)
        await m.updateAll()
        let ran = updater.ranItems.last!
        #expect(ran.count == 9)
        #expect(ran.allSatisfy { $0.notifyOnly == nil })
        #expect(ran.map(\.id) == RunPlanner.updateAll(ran).map(\.id))
    }

    @Test func updateGroupRunsOnlyThatGroupsRunnableItems() async {
        let updater = StubUpdater()
        let m = makeModel(Fixtures.populatedResults, updater: updater)
        await m.updateGroup(String(UpdateGroup.npm.rawValue))
        #expect(updater.ranItems.last?.map(\.name) == ["@playwright/mcp", "firebase-tools", "playwright"])
    }

    /// Changed by D-013 (task 14): this used to also assert that a major item never runs; now only macOS items are
    /// notify only for single updates (the major row has its own Update button, see MajorUpdateTests).
    @Test func macOSItemsAreNeverUpdated() async {
        let updater = StubUpdater()
        let m = makeModel(Fixtures.populatedResults, updater: updater)
        await m.update(itemID: Fixtures.macTahoe.id)
        await m.update(itemID: Fixtures.mac27.id)
        await m.updateGroup(String(UpdateGroup.macOS.rawValue))
        #expect(updater.ranItems.isEmpty)
    }

    /// The stub run stays active until the test opens the gate: the mid-run checks no longer depend on observing
    /// the state within a fixed window (it used to be 50 ms and failed under a loaded full `swift test`).
    @Test func runProgressEventsDriveTheRunState() async {
        let updater = StubUpdater()
        let finishRun = Gate()
        updater.script = { u, items in
            // Only the first run waits: a second run that wrongly starts while one is active returns at once,
            // so it fails the `ranItems.count == 1` check below instead of hanging on the gate.
            guard u.ranItems.count == 1 else { return nil }
            let a = ItemRunState(item: items[0], status: .queued), b = ItemRunState(item: items[1], status: .queued)
            u.emit(.runStarted([a, b]))
            var a1 = a; a1.status = .updating
            u.emit(.itemChanged(a1))
            await finishRun.wait()
            return RunSummary(items: [ItemRunState(item: items[0], status: .done), ItemRunState(item: items[1], status: .failed(exitCode: 1, message: nil))], stopped: false)
        }
        let m = makeModel([target(.npm, [Fixtures.firebase, Fixtures.playwright])], updater: updater)
        let t = Task { await m.updateAll() }
        for _ in 0..<500 where !m.isRunning || m.runItems.first?.status != .updating { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(m.isRunning)
        #expect(m.popoverState.mode == .running)
        #expect(m.popoverState.title == "Updating 1 of 2")
        #expect(m.popoverState.footer == .stop(requested: false))
        // A second run while one is active is ignored.
        await m.updateAll()
        #expect(updater.ranItems.count == 1)
        finishRun.open()
        await t.value
        #expect(!m.isRunning)
        #expect(m.popoverState.footer == .done)
        #expect(m.popoverState.title == "1 updated, 1 failed")
        // The done item is no longer outdated.
        #expect(m.allItems.map(\.name) == ["playwright"])
        #expect(m.runNote == "1 done · 1 failed")
        m.dismissRun()
        #expect(m.popoverState.mode == .list)
    }

    @Test func runStateGroupsPasswordItemsLast() {
        let s = Fixtures.updating()
        #expect(s.groups.map(\.title) == ["Homebrew", "npm global", "Rust / uv", "Needs password (runs last)"])
        #expect(s.groups.last?.rows.map(\.sourcePrefix) == ["Homebrew", "App Store", "App Store"])
        #expect(s.title == "Updating 2 of 9")
        let failed = s.groups[1].rows[2]
        #expect(failed.trailing == .status(.failed, canViewLog: true))
        #expect(failed.logTail?.hasPrefix("npm error code EACCES") == true)
    }

    @Test func stopAfterCurrentIsForwardedOnce() async {
        let updater = StubUpdater()
        let m = makeModel([], updater: updater)
        m.restoreRun(items: [ItemRunState(item: Fixtures.firebase, status: .updating)], running: true)
        await m.stopAfterCurrent(); await m.stopAfterCurrent()
        #expect(updater.stopCalls == 1)
        #expect(m.popoverState.footer == .stop(requested: true))
    }

    // MARK: System actions

    @Test func copyCommandAndOpenActions() {
        let system = StubSystem()
        let m = makeModel(Fixtures.populatedResults, system: system)
        m.copyCommand(itemID: Fixtures.npmMajor.id)
        #expect(system.copied.last == "npm install -g npm@12.2.3")
        m.openAppStore(); m.openSoftwareUpdate()
        #expect(system.calls == ["appstore", "softwareupdate"])
        m.copyCommand(itemID: "nope:nothing")
        #expect(system.copied.count == 1)
    }

    @Test func appStoreHeaderOffersOpenAppStore() {
        let s = makeModel(Fixtures.populatedResults).popoverState
        #expect(s.groups.first { $0.title == "App Store" }?.link == .openAppStore)
        #expect(s.groups.first { $0.title == "macOS" }?.link == nil)
        #expect(s.groups.first { $0.title == "pnpm global" }?.link == nil)
    }

    // MARK: Log window

    @Test func viewLogParsesTheItemsLogFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bumpbar-ui-\(UUID().uuidString)")
        let store = LogStore(directory: dir)
        let log = store.create(item: Fixtures.playwright, commandLine: "npm install -g playwright@1.65.1", started: Date())
        log.write(result: "Failed", exitCode: 243, note: nil, stdout: "npm http fetch GET 200 x", stderr: "npm error code EACCES\nnpm error syscall rename")
        let logs = StubLogReader()
        logs.files[log.url.path] = try String(contentsOf: log.url, encoding: .utf8)
        let m = makeModel([], logs: logs)
        m.restoreRun(items: [ItemRunState(item: Fixtures.playwright, status: .failed(exitCode: 243, message: nil), logPath: log.url.path)], running: false)
        m.viewLog(itemID: Fixtures.playwright.id)
        let v = try #require(m.viewedLog)
        #expect(v.title == "playwright: update failed")
        #expect(v.result == "Failed, exit code 243")
        #expect(v.source == "npm global")
        #expect(v.lines.first?.text == "$ npm install -g playwright@1.65.1")
        #expect(v.lines.filter { $0.kind == .error }.map(\.text) == ["npm error code EACCES", "npm error syscall rename"])
        m.closeLog()
        #expect(m.viewedLog == nil)
        try? FileManager.default.removeItem(at: dir)
    }
}
