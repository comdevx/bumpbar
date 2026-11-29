import Testing
import Foundation
import BumpbarCore
@testable import BumpbarUI

private func waitFor(timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return await condition()
}

/// Injected clock the tests move by hand.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ d: Date) { current = d }
    var date: Date { get { lock.withLock { current } } set { lock.withLock { current = newValue } } }
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

/// Checker whose steps wait for the test: `started` is awaited for every target, then the target's gate.
final class SteppedChecker: Checking, @unchecked Sendable {
    private let lock = NSLock()
    private var gates: [CheckTarget: Gate] = [:]
    private(set) var calls = 0
    var results: [SourceResult] = []
    var failAll = false
    func gate(_ t: CheckTarget) -> Gate { lock.withLock { if let g = gates[t] { return g }; let g = Gate(); gates[t] = g; return g } }
    var autoOpen = false
    func checkAll(_ targets: [CheckTarget], started: @Sendable (CheckTarget) async -> Void) async -> [SourceResult] {
        lock.withLock { calls += 1 }
        var out: [SourceResult] = []
        for t in targets {
            await started(t)
            if !autoOpen { await gate(t).wait() }
            out.append(failAll ? .failed(t, "boom") : (results.first { $0.target == t } ?? SourceResult(target: t)))
        }
        return out
    }
}

@MainActor
struct MajorUpdateTests {
    func makeModel(_ results: [SourceResult], defaults: UserDefaults = isolatedDefaults(), updater: StubUpdater = StubUpdater(),
                   system: StubSystem = StubSystem()) -> AppModel {
        let m = AppModel(checker: StubChecker(results), runner: updater, system: system, logReader: StubLogReader(),
                         defaults: defaults, now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar, currentMacOSVersion: "26.6.2")
        m.setResults(results, checkedAt: Fixtures.date(9, 0))
        return m
    }

    @Test func majorUpdateRunsExactlyThatItem() async {
        let updater = StubUpdater()
        let m = makeModel(Fixtures.populatedResults, updater: updater)
        await m.update(itemID: Fixtures.nestMajor.id)
        #expect(updater.ranItems.count == 1)
        #expect(updater.ranItems.first?.map(\.id) == [Fixtures.nestMajor.id])
        // Done items leave the list; the other majors stay.
        #expect(!m.allItems.contains { $0.id == Fixtures.nestMajor.id })
        #expect(m.allItems.contains { $0.id == Fixtures.npmMajor.id })
    }

    @Test func macOSItemsNeverRunEvenWhenUpdateIsCalledDirectly() async {
        let updater = StubUpdater()
        let m = makeModel(Fixtures.populatedResults, updater: updater)
        for item in [Fixtures.macTahoe, Fixtures.mac27] { await m.update(itemID: item.id) }
        await m.updateGroup(String(UpdateGroup.macOS.rawValue))
        #expect(updater.ranItems.isEmpty)
        #expect(m.runItems.isEmpty && !m.isRunning)
    }

    @Test func updateAllAndUpdateGroupExcludeMajors() async {
        let updater = StubUpdater()
        let m = makeModel(Fixtures.populatedResults, updater: updater)
        await m.updateGroup(String(UpdateGroup.npm.rawValue))
        #expect(updater.ranItems.last?.map(\.name) == ["@playwright/mcp", "firebase-tools", "playwright"])
        await m.updateGroup(String(UpdateGroup.pnpm.rawValue))   // only a major in this group
        #expect(updater.ranItems.count == 1)
        let again = makeModel(Fixtures.populatedResults, updater: updater)
        #expect(again.updateAllCount == 9)
        await again.updateAll()
        #expect(updater.ranItems.last?.count == 9)
        #expect(updater.ranItems.last?.allSatisfy { $0.notifyOnly == nil } == true)
    }

    @Test func majorGroupOfOnlyMajorsHasNoUpdateGroupLinkAndIsCollapsed() {
        let m = makeModel(Fixtures.populatedResults)
        let pnpm = m.popoverState.groups.first { $0.title == "pnpm global" }!
        #expect(pnpm.rows.isEmpty && pnpm.link == nil && pnpm.collapsed == nil)
        #expect(pnpm.major == MajorState(count: 1, expanded: false, rows: []))
        #expect(MajorState(count: 1, expanded: false, rows: []).count == 1)
    }

    @Test func majorRowSitsOnTopOfShortAndLongGroups() {
        let short = makeModel([target(.npm, [Fixtures.firebase, Fixtures.nestMajor])])
        #expect(short.popoverState.groups[0].major?.count == 1)
        let many = (1...16).map { item(.npm, "t\($0)", "1.0.0", "1.1.0") } + [Fixtures.nestMajor]
        let long = makeModel([target(.npm, many)])
        let g = long.popoverState.groups[0]
        #expect(g.collapsed == false && g.major == MajorState(count: 1, expanded: false, rows: []))
        #expect(g.rows.allSatisfy { $0.trailing == .update })
    }

    @Test func openStateOfTheMajorRowPersistsAcrossModels() {
        let defaults = isolatedDefaults()
        let results = Fixtures.populatedResults
        let m = makeModel(results, defaults: defaults)
        let npmID = String(UpdateGroup.npm.rawValue)
        m.toggleMajor(npmID)
        #expect(m.popoverState.groups.first { $0.title == "npm global" }?.major?.expanded == true)
        let again = makeModel(results, defaults: defaults)
        #expect(again.popoverState.groups.first { $0.title == "npm global" }?.major?.expanded == true)
        #expect(again.popoverState.groups.first { $0.title == "pnpm global" }?.major?.expanded == false)
        again.toggleMajor(npmID)
        #expect(makeModel(results, defaults: defaults).popoverState.groups.first { $0.title == "npm global" }?.major?.expanded == false)
    }

    @Test func copyCommandStillCopiesTheMajorCommand() {
        let system = StubSystem()
        let m = makeModel(Fixtures.populatedResults, system: system)
        m.copyCommand(itemID: Fixtures.nestMajor.id)
        #expect(system.copied == ["npm install -g @nestjs/cli@12.0.15"])
        m.copyCommand(itemID: Fixtures.macTahoe.id)   // macOS has no command
        #expect(system.copied.count == 1)
    }
}

@MainActor
struct CheckProgressTests {
    let t0 = Fixtures.date(9, 30)

    func makeModel(checker: any Checking, clock: TestClock, ticker: @escaping @Sendable () -> AsyncStream<Void> = { AsyncStream { _ in } },
                   updater: StubUpdater = StubUpdater(), checkedAt: Date? = nil) -> AppModel {
        let m = AppModel(checker: checker, runner: updater, system: StubSystem(), logReader: StubLogReader(),
                         defaults: isolatedDefaults(), now: { clock.date }, calendar: Fixtures.calendar,
                         ticker: ticker, currentMacOSVersion: "26.6.2")
        m.setResults([target(.npm, [Fixtures.firebase])], checkedAt: checkedAt ?? Fixtures.date(9, 0))
        return m
    }

    func disable(_ m: AppModel, keep: [SourceToggle]) {
        for s in SourceToggle.allCases { m.setEnabled(s, keep.contains(s)) }
    }

    @Test func subtitleNamesTheSourceAndItsPosition() async {
        let clock = TestClock(t0), checker = SteppedChecker()
        let m = makeModel(checker: checker, clock: clock)
        disable(m, keep: [.homebrew, .npm, .appStore, .macOS])
        m.setResults([target(.npm, [Fixtures.firebase])], checkedAt: Fixtures.date(9, 0))
        let run = Task { await m.checkNow() }
        // Order is the group order: Homebrew, App Store, npm, macOS.
        #expect(await waitFor { m.popoverState.subtitle == "Checking Homebrew… · 1 of 4" })
        #expect(m.popoverState.isBusy)
        checker.gate(.homebrew).open()
        #expect(await waitFor { m.popoverState.subtitle == "Checking App Store… · 2 of 4" })
        checker.gate(.appStore).open()
        #expect(await waitFor { m.popoverState.subtitle == "Checking npm… · 3 of 4" })
        // The list keeps the last results while checking.
        #expect(m.popoverState.title == "1 update available")
        checker.gate(.npm).open()
        #expect(await waitFor { m.popoverState.subtitle == "Checking macOS updates… · 4 of 4" })
        checker.gate(.macOS).open()
        await run.value
    }

    @Test func labelsOfAllSources() {
        #expect(SourceToggle.allCases.map(\.progressName) == ["Homebrew", "npm", "pnpm", "Rust", "uv", "App Store", "macOS updates"])
    }

    @Test func elapsedSecondsAppearOnlyAfterTenSecondsOnOneSource() async {
        let clock = TestClock(t0), checker = SteppedChecker()
        let m = makeModel(checker: checker, clock: clock)
        disable(m, keep: [.npm, .macOS])
        let run = Task { await m.checkNow() }
        #expect(await waitFor { m.popoverState.subtitle == "Checking npm… · 1 of 2" })
        clock.advance(10)
        #expect(m.popoverState.subtitle == "Checking npm… · 1 of 2")      // not yet: needs to be longer than 10 s
        clock.advance(0.5)
        #expect(m.popoverState.subtitle == "Checking npm… · 1 of 2 · 10 s")
        clock.advance(13.6)
        #expect(m.popoverState.subtitle == "Checking npm… · 1 of 2 · 24 s")
        // The next source starts its own timer.
        checker.gate(.npm).open()
        #expect(await waitFor { m.popoverState.subtitle == "Checking macOS updates… · 2 of 2" })
        clock.advance(3)
        #expect(m.popoverState.subtitle == "Checking macOS updates… · 2 of 2")
        checker.gate(.macOS).open()
        await run.value
    }

    @Test func tickerRefreshesTheElapsedSeconds() async {
        let clock = TestClock(t0), checker = SteppedChecker()
        let box = TickBox()
        let m = makeModel(checker: checker, clock: clock, ticker: { box.stream() })
        disable(m, keep: [.npm])
        let run = Task { await m.checkNow() }
        #expect(await waitFor { m.checkProgress != nil })
        #expect(await waitFor { box.started })
        let before = m.checkTicks
        clock.advance(12)
        box.tick()
        #expect(await waitFor { m.checkTicks == before + 1 })
        #expect(m.popoverState.subtitle == "Checking npm… · 1 of 1 · 12 s")
        checker.gate(.npm).open()
        await run.value
        box.tick()   // after the check no tick is processed
        #expect(m.checkTicks == before + 1)
    }

    @Test func subtitleReturnsToNormalAfterTheCheck() async {
        let clock = TestClock(t0), checker = SteppedChecker()
        checker.autoOpen = true
        let m = makeModel(checker: checker, clock: clock)
        disable(m, keep: [.npm])
        await m.checkNow()
        #expect(!m.isChecking && m.checkProgress == nil)
        #expect(m.popoverState.subtitle == "Last checked today 09:30 · next tomorrow 09:00")
    }
}

final class TickBox: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: AsyncStream<Void>.Continuation?
    var started: Bool { lock.withLock { cont != nil } }
    func stream() -> AsyncStream<Void> { AsyncStream { c in lock.withLock { cont = c } } }
    func tick() { lock.withLock { cont }?.yield() }
}

@MainActor
struct AutoCheckOnOpenTests {
    let now = Fixtures.date(12, 0)

    func makeModel(checker: any Checking, clock: TestClock, updater: StubUpdater = StubUpdater(), checkedAt: Date?) -> AppModel {
        let m = AppModel(checker: checker, runner: updater, system: StubSystem(), logReader: StubLogReader(),
                         defaults: isolatedDefaults(), now: { clock.date }, calendar: Fixtures.calendar, currentMacOSVersion: "26.6.2")
        m.setResults([], checkedAt: checkedAt)
        return m
    }

    @Test func staleResultsStartACheckOnOpen() async {
        let clock = TestClock(now), checker = StubChecker([target(.npm, [Fixtures.firebase])])
        let m = makeModel(checker: checker, clock: clock, checkedAt: now.addingTimeInterval(-3601))
        m.popoverOpened()
        await m.waitForAutoCheck()
        #expect(checker.requested.count == 1)
        #expect(m.lastChecked == now && m.totalCount == 1)
    }

    @Test func freshResultsAndTheExactHourDoNotCheck() async {
        let clock = TestClock(now), checker = StubChecker()
        let fresh = makeModel(checker: checker, clock: clock, checkedAt: now.addingTimeInterval(-3599))
        fresh.popoverOpened(); await fresh.waitForAutoCheck()
        let edge = makeModel(checker: checker, clock: clock, checkedAt: now.addingTimeInterval(-3600))
        edge.popoverOpened(); await edge.waitForAutoCheck()
        #expect(checker.requested.isEmpty)
    }

    @Test func neverCheckedCountsAsStale() async {
        let clock = TestClock(now), checker = StubChecker()
        let m = makeModel(checker: checker, clock: clock, checkedAt: nil)
        m.popoverOpened(); await m.waitForAutoCheck()
        #expect(checker.requested.count == 1)
    }

    @Test func aLastCheckInTheFutureCountsAsStale() async {
        let clock = TestClock(now), checker = StubChecker()
        let m = makeModel(checker: checker, clock: clock, checkedAt: now.addingTimeInterval(7200))   // clock moved back
        m.popoverOpened(); await m.waitForAutoCheck()
        #expect(checker.requested.count == 1)
        #expect(m.lastChecked == now)
        // No loop: the next open sees a fresh check.
        m.popoverOpened(); await m.waitForAutoCheck()
        #expect(checker.requested.count == 1)
    }

    @Test func manyOpensDuringACheckStartExactlyOne() async {
        let clock = TestClock(now), checker = SteppedChecker()
        let m = makeModel(checker: checker, clock: clock, checkedAt: nil)
        for _ in 0..<20 { m.popoverOpened() }
        #expect(await waitFor { m.isChecking })
        for _ in 0..<20 { m.popoverOpened() }          // opens while the check runs
        checker.gate(.homebrew).open()
        for t in CheckTarget.allCases { checker.gate(t).open() }
        await m.waitForAutoCheck()
        #expect(checker.calls == 1)
    }

    @Test func closingThePopoverDoesNotCancelTheCheck() async {
        // The check belongs to the model, not to the popover view: nothing the view does can cancel it.
        let clock = TestClock(now), checker = SteppedChecker()
        checker.results = [target(.npm, [Fixtures.firebase])]
        let m = makeModel(checker: checker, clock: clock, checkedAt: nil)
        m.popoverOpened()
        #expect(await waitFor { m.isChecking })
        // (popover closed here: no model call exists for it) ... and reopened
        m.popoverOpened()
        for t in CheckTarget.allCases { checker.gate(t).open() }
        await m.waitForAutoCheck()
        #expect(!m.isChecking && m.totalCount == 1 && m.lastChecked == now)
        #expect(checker.calls == 1)
    }

    @Test func aFinishedCheckResetsTheWindow() async {
        let clock = TestClock(now), checker = StubChecker()
        let m = makeModel(checker: checker, clock: clock, checkedAt: nil)
        m.popoverOpened(); await m.waitForAutoCheck()
        for _ in 0..<5 { m.popoverOpened(); await m.waitForAutoCheck() }
        #expect(checker.requested.count == 1)
        clock.advance(3601)
        m.popoverOpened(); await m.waitForAutoCheck()
        #expect(checker.requested.count == 2)
    }

    @Test func aFailedCheckAlsoResetsTheWindow() async {
        let clock = TestClock(now), checker = SteppedChecker()
        checker.autoOpen = true; checker.failAll = true
        let m = makeModel(checker: checker, clock: clock, checkedAt: nil)
        m.popoverOpened(); await m.waitForAutoCheck()
        #expect(m.results.values.allSatisfy { if case .failed = $0.status { true } else { false } })
        for _ in 0..<5 { m.popoverOpened(); await m.waitForAutoCheck() }
        #expect(checker.calls == 1)
    }

    @Test func noAutoCheckWhileAnUpdateRunIsInProgress() async {
        let clock = TestClock(now), checker = StubChecker(), updater = StubUpdater()
        let gate = Gate()
        updater.script = { _, items in
            await gate.wait()
            return RunSummary(items: items.map { ItemRunState(item: $0, status: .done) }, stopped: false)
        }
        let m = makeModel(checker: checker, clock: clock, updater: updater, checkedAt: nil)
        m.setResults([target(.npm, [Fixtures.firebase])], checkedAt: nil)
        let run = Task { await m.update(itemID: Fixtures.firebase.id) }
        #expect(await waitFor { m.isRunning })
        m.popoverOpened(); await m.waitForAutoCheck()
        #expect(checker.requested.isEmpty)
        gate.open()
        await run.value
    }

    @Test func qaAndDemoLaunchesCanSwitchTheAutoCheckOff() async {
        let clock = TestClock(now), checker = StubChecker()
        let m = makeModel(checker: checker, clock: clock, checkedAt: nil)
        m.autoCheckOnOpen = false
        m.popoverOpened(); await m.waitForAutoCheck()
        #expect(checker.requested.isEmpty)
    }
}
