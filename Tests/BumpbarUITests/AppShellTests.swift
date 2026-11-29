import Testing
import Foundation
import BumpbarCore
@testable import BumpbarUI

@MainActor
final class StubNotifier: Notifying {
    private(set) var posted: [(title: String, body: String)] = []
    private(set) var authRequests = 0
    func requestAuthorization() { authRequests += 1 }
    func post(title: String, body: String) { posted.append((title, body)) }
}

@MainActor
final class StubLoginItem: LoginItemControlling {
    var status: LoginItemStatus = .notRegistered
    var registerResult: LoginItemStatus = .enabled
    var failWith: Error?
    private(set) var openedSettings = 0
    func register() throws { if let failWith { throw failWith }; status = registerResult }
    func unregister() throws { status = .notRegistered }
    func openLoginItemsSettings() { openedSettings += 1 }
}

@MainActor
struct AppShellTests {
    // Gregorian on purpose: the machine's current calendar can be Buddhist, which shifts the year.
    let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }()
    func day(_ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: h, minute: m))! }

    // 2026-11-26 09:30 unless a test moves the clock; daily time 09:00.
    nonisolated static let base: Date = { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 9, minute: 30))! }()
    final class Clock: @unchecked Sendable {
        nonisolated(unsafe) var date = AppShellTests.base
    }

    func makeModel(checker: StubChecker = StubChecker(), updater: StubUpdater = StubUpdater(), clock: Clock = Clock(),
                   notifier: StubNotifier? = nil, results: ResultsStore? = nil, state: RunStateStore? = nil,
                   login: StubLoginItem? = nil, defaults: UserDefaults = isolatedDefaults()) -> AppModel {
        AppModel(checker: checker, runner: updater, system: StubSystem(), logReader: StubLogReader(), defaults: defaults,
                 now: { clock.date }, calendar: cal, notifier: notifier, resultsStore: results, runStateStore: state,
                 loginItem: login, wakeDelay: 0, currentMacOSVersion: "26.6.2")
    }

    let a = item(.npm, "a", "1.0.0", "1.1.0")
    let b = item(.npm, "b", "1.0.0", "1.1.0")
    let c = item(.npm, "c", "1.0.0", "1.1.0")

    // MARK: Notifications

    @Test func notifiesOnlyForIdsThatAppearedSincePreviousResult() async {
        let checker = StubChecker([target(.npm, [a, b])])
        let n = StubNotifier()
        let m = makeModel(checker: checker, notifier: n)
        m.setResults([target(.npm, [a])], checkedAt: day(9, 0))
        await m.checkNow()
        #expect(n.posted.count == 1)
        #expect(n.posted[0].title == "1 new update" && n.posted[0].body == "b")
        // Same result again: nothing new, no notification.
        await m.checkNow()
        #expect(n.posted.count == 1)
        // A third item appears.
        checker.results = [target(.npm, [a, b, c])]
        await m.checkNow()
        #expect(n.posted.count == 2 && n.posted[1].body == "c")
    }

    @Test func noNotificationWhenSettingIsOffOrNothingFound() async {
        let n = StubNotifier()
        let m = makeModel(checker: StubChecker([target(.npm, [a])]), notifier: n)
        m.notifyOnNew = false
        await m.checkNow()
        #expect(n.posted.isEmpty)
        let empty = makeModel(checker: StubChecker([target(.npm, [])]), notifier: n)
        await empty.checkNow()
        #expect(n.posted.isEmpty)
    }

    // MARK: Schedule and wake

    @Test func timerTargetsTheNextConfiguredTime() async {
        let clock = Clock()
        let m = makeModel(clock: clock)
        m.setResults([], checkedAt: day(9, 5))
        await m.startScheduling()
        #expect(m.nextScheduledRun == day(9, 0).addingTimeInterval(86_400))   // 09:30 is past 09:00: tomorrow
        m.dailyTime = DailyTime(hour: 18, minute: 15)
        #expect(m.nextScheduledRun == day(18, 15))
    }

    @Test func wakeChecksWhenTheScheduledRunWasMissed() async {
        let clock = Clock()
        let checker = StubChecker([target(.npm, [a])])
        let m = makeModel(checker: checker, clock: clock)
        m.setResults([], checkedAt: day(8, 0))   // last check before today's 09:00
        #expect(m.checkIsMissed)
        await m.handleWake()
        #expect(checker.requested.count == 1)
        #expect(m.lastChecked == clock.date)
        // Woke again right after: the check is current, nothing to catch up.
        await m.handleWake()
        #expect(checker.requested.count == 1)
    }

    @Test func wakeDoesNothingWhenTheLastCheckIsAfterTheScheduledTime() async {
        let checker = StubChecker()
        let m = makeModel(checker: checker)
        m.setResults([], checkedAt: day(9, 10))
        await m.handleWake()
        #expect(checker.requested.isEmpty)
    }

    @Test func wakeAfterOvernightSleepChecksAndFirstLaunchChecks() async {
        let clock = Clock()
        let checker = StubChecker()
        let m = makeModel(checker: checker, clock: clock)
        #expect(m.checkIsMissed)                                   // never checked
        m.setResults([], checkedAt: day(9, 10))
        clock.date = cal.date(byAdding: .day, value: 1, to: day(9, 5))!   // next day 09:05
        await m.handleWake()
        #expect(checker.requested.count == 1)
    }

    @Test func scheduledFireChecksAndRearms() async {
        let checker = StubChecker()
        let m = makeModel(checker: checker)
        await m.startScheduling()           // never checked: catches up once
        let before = checker.requested.count
        await m.scheduledRunFired()
        #expect(checker.requested.count == before + 1)
        #expect(m.nextScheduledRun != nil)
    }

    /// Regression (2026-11-27): the daily timer was armed at the absolute date from the injected clock, so once
    /// real time passed that date (fixture "tomorrow 09:00") it fired at once and `scheduledFireChecksAndRearms`
    /// counted an extra check. The timer must wait for the interval the model's clock says is left.
    @Test func armedTimerWaitsForTheModelClockInterval() async {
        let checker = StubChecker()
        let clock = Clock()
        clock.date = cal.date(from: DateComponents(year: 2020, month: 1, day: 1, hour: 9, minute: 30))!
        let m = makeModel(checker: checker, clock: clock)
        m.setResults([], checkedAt: clock.date)     // not missed: no catch-up check
        await m.startScheduling()
        let before = checker.requested.count
        try? await Task.sleep(for: .milliseconds(300))      // main run loop turns: a past-dated timer fires here
        #expect(checker.requested.count == before, "timer fired early: \(checker.requested.count - before) extra checks")
    }

    @Test func checkIsBlockedWhileAnUpdateRuns() async {
        let updater = StubUpdater()
        updater.busy = true     // core refuses beginCheck during a run
        let checker = StubChecker([target(.npm, [a])])
        let m = makeModel(checker: checker, updater: updater)
        await m.scheduledRunFired()
        #expect(checker.requested.isEmpty)
    }

    // MARK: Persistence and recovery

    @Test func resultsSurviveARelaunch() async {
        let store = ResultsStore(directory: tempDir("persist"))
        let m = makeModel(checker: StubChecker([target(.npm, [a, b])]), results: store)
        await m.checkNow()
        let again = makeModel(results: store)
        again.restoreAtLaunch()
        #expect(again.totalCount == 2)
        #expect(again.lastChecked == m.lastChecked)
        #expect(again.allItems.map(\.id) == ["npm:a", "npm:b"])
    }

    @Test func runFinishUpdatesStoredResults() async {
        let store = ResultsStore(directory: tempDir("persist-run"))
        let m = makeModel(checker: StubChecker([target(.npm, [a, b])]), results: store)
        await m.checkNow()
        await m.update(itemID: "npm:a")   // stub updater reports Done
        #expect(store.load()?.results.flatMap(\.items).map(\.id) == ["npm:b"])
    }

    @Test func unfinishedRunComesBackAsInterrupted() throws {
        let dir = tempDir("recover")
        let state = RunStateStore(directory: dir)
        state.save(RunSnapshot(runID: "r", startedAt: day(9, 0), items: [
            ItemRunState(item: a, status: .done), ItemRunState(item: b, status: .updating), ItemRunState(item: c, status: .queued),
        ], finished: false))
        let m = makeModel(state: state)
        m.restoreAtLaunch()
        #expect(m.runItems.map(\.status) == [.interrupted, .interrupted])   // the finished item is not shown again
        #expect(!m.isRunning && m.runFinished)
        #expect(m.popoverState.subtitle == "Last run was interrupted")
        // Recovery happens once.
        let second = makeModel(state: state)
        second.restoreAtLaunch()
        #expect(second.runItems.isEmpty)
    }

    // MARK: Login item

    @Test func loginToggleRegistersAndReflectsStatus() {
        let login = StubLoginItem()
        let m = makeModel(login: login)
        #expect(!m.openAtLogin)
        m.setOpenAtLogin(true)
        #expect(m.openAtLogin && m.loginStatus == .enabled && m.loginHint == nil)
        m.setOpenAtLogin(false)
        #expect(!m.openAtLogin && m.loginStatus == .notRegistered)
    }

    @Test func loginNeedingApprovalShowsHintAndOpensSettings() {
        let login = StubLoginItem()
        login.registerResult = .requiresApproval
        let m = makeModel(login: login)
        m.setOpenAtLogin(true)
        #expect(!m.openAtLogin && m.loginStatus == .requiresApproval)
        #expect(m.loginHint != nil && login.openedSettings == 1)
    }

    @Test func loginFailureIsReportedNotThrown() {
        struct Boom: Error {}
        let login = StubLoginItem()
        login.failWith = Boom()
        let m = makeModel(login: login)
        m.setOpenAtLogin(true)
        #expect(!m.openAtLogin && m.loginHint == "(could not change)")
    }

    // MARK: Quit

    @Test func quitDecisionNeedsConfirmationOnlyDuringARun() {
        #expect(QuitPolicy.decide(isRunning: false) == .quitNow)
        #expect(QuitPolicy.decide(isRunning: true) == .confirm)
    }

    @Test func quitIdleTerminatesWithoutAskingAndWipes() {
        let m = makeModel()
        var asked = 0, wiped = 0, terminated = 0
        m.confirmQuitDuringRun = { asked += 1; return true }
        m.beforeTerminate = { wiped += 1 }
        m.terminateApp = { terminated += 1 }
        m.requestQuit()
        #expect(asked == 0 && wiped == 1 && terminated == 1)
    }

    @Test func quitDuringRunAsksAndKeepRunningDoesNotTerminate() async {
        let updater = StubUpdater()
        var m: AppModel!
        var answer = false
        var asked = 0, wiped = 0, terminated = 0
        updater.script = { _, _ in
            await MainActor.run {
                m.confirmQuitDuringRun = { asked += 1; return answer }
                m.beforeTerminate = { wiped += 1 }
                m.terminateApp = { terminated += 1 }
                m.requestQuit()                 // keep running
                answer = true
                m.requestQuit()                 // confirmed
            }
            return nil
        }
        m = makeModel(checker: StubChecker([target(.npm, [a])]), updater: updater)
        m.setResults([target(.npm, [a])], checkedAt: day(9, 0))
        await m.update(itemID: "npm:a")
        #expect(asked == 2)
        #expect(wiped == 1 && terminated == 1)
    }

    // MARK: Single instance

    @Test func secondLaunchActivatesTheFirstAndExits() {
        let running = [RunningApp(pid: 10, bundleID: "com.apple.finder"), RunningApp(pid: 500, bundleID: "com.local.bumpbar"), RunningApp(pid: 900, bundleID: "com.local.bumpbar")]
        #expect(SingleInstance.decide(running: running, ownPID: 900) == .activateOtherAndExit(pid: 500))
        #expect(SingleInstance.decide(running: running, ownPID: 500) == .activateOtherAndExit(pid: 900))
    }

    @Test func aloneOrOtherAppsMeansProceed() {
        #expect(SingleInstance.decide(running: [RunningApp(pid: 900, bundleID: "com.local.bumpbar")], ownPID: 900) == .proceed)
        #expect(SingleInstance.decide(running: [RunningApp(pid: 1, bundleID: nil), RunningApp(pid: 2, bundleID: "com.local.bumpbar-other")], ownPID: 900) == .proceed)
        #expect(SingleInstance.decide(running: [], ownPID: 900) == .proceed)
    }

    // MARK: QA hook

    @Test func qaHookNeedsTheExplicitArgument() {
        #expect(!QAPasswordCheck.isRequested([]))
        #expect(!QAPasswordCheck.isRequested(["/x/Bumpbar", "--qa-password-checkx", "qa-password-check"]))
        #expect(QAPasswordCheck.isRequested(["/x/Bumpbar", "--qa-password-check"]))
    }

    @Test func qaCommandBuilderOnlyBuildsTheQAItem() throws {
        let cmd = try QAPasswordCheck.commandBuilder(QAPasswordCheck.item)
        #expect(cmd.executable == "/usr/bin/sudo" && cmd.arguments == ["-A", "-k", "/usr/bin/true"])
        #expect(QAPasswordCheck.item.needsPassword)
        #expect(throws: UpdateCommandError.self) { try QAPasswordCheck.commandBuilder(a) }
    }

    @Test func leakScanFindsTheSecretAndOnlyThat() throws {
        let dir = tempDir("leak")
        try Data("clean log\n".utf8).write(to: dir.appendingPathComponent("clean.log"))
        try Data("oops hunter2! here".utf8).write(to: dir.appendingPathComponent("dirty.log"))
        let single = dir.appendingPathComponent("single.json")
        try Data("{}".utf8).write(to: single)
        let hits = QAPasswordCheck.filesContaining(Array("hunter2!".utf8), under: [dir, single, dir.appendingPathComponent("missing")])
        #expect(hits.map(\.lastPathComponent) == ["dirty.log"])
        #expect(QAPasswordCheck.filesContaining([], under: [dir]).isEmpty)
    }

    @Test func qaReportPassesOnlyWhenDoneTypedAndClean() {
        let ok = QAPasswordCheck.report(status: "done", logPath: "/l", promptCount: 1, typed: true, leaks: [], scanned: [])
        #expect(ok.contains("RESULT: PASS"))
        #expect(QAPasswordCheck.report(status: "failed", logPath: nil, promptCount: 1, typed: true, leaks: [], scanned: []).contains("RESULT: FAIL"))
        #expect(QAPasswordCheck.report(status: "done", logPath: nil, promptCount: 1, typed: true, leaks: [URL(fileURLWithPath: "/x")], scanned: []).contains("RESULT: FAIL"))
        #expect(QAPasswordCheck.report(status: "done", logPath: nil, promptCount: 1, typed: false, leaks: [], scanned: []).contains("RESULT: FAIL"))
    }

    func tempDir(_ name: String) -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("bumpbar-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
}

/// Regression (owner QA run 2026-11-26): `--qa-password-check` saved its one-item run over the real
/// last-results.json, so the next launch showed "Everything is up to date". QA and demo modes must not persist results.
@Suite("Results persistence by launch mode")
struct ResultsPersistenceModeTests {
    @Test func normalLaunchPersists() {
        #expect(AppServices.persistsResults(arguments: ["/x/Bumpbar"], environment: [:]))
    }
    @Test func qaPasswordCheckDoesNotPersist() {
        #expect(!AppServices.persistsResults(arguments: ["/x/Bumpbar", "--qa-password-check"], environment: [:]))
    }
    @Test func demoItemsDoNotPersist() {
        #expect(!AppServices.persistsResults(arguments: ["/x/Bumpbar"], environment: ["BUMPBAR_DEMO_ITEMS": "40"]))
    }
}

/// The wiring itself: the model `AppServices` builds must get the real store on a normal launch and none on QA/demo
/// launches (the predicate test above cannot see a call site that ignores it).
@MainActor
@Suite("Results store wiring by launch mode")
struct ResultsStoreWiringTests {
    func build(_ arguments: [String], _ environment: [String: String], dir: URL) -> AppModel {
        AppServices.makeModel(arguments: arguments, environment: environment,
                              checker: StubChecker([target(.npm, [item(.npm, "a", "1.0.0", "1.1.0")])]), runner: StubUpdater(),
                              defaults: isolatedDefaults(), notifier: nil, resultsStore: ResultsStore(directory: dir),
                              runStateStore: nil, loginItem: nil)
    }
    func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("bumpbar-wiring-\(UUID().uuidString)")
    }
    func written(_ dir: URL) -> Bool { FileManager.default.fileExists(atPath: dir.appendingPathComponent("last-results.json").path) }

    @Test func normalLaunchWritesResultsToTheRealStore() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let m = build(["/x/Bumpbar"], [:], dir: dir)
        await m.checkNow()
        #expect(written(dir))
        #expect(ResultsStore(directory: dir).load()?.results.first?.items.first?.name == "a")
    }

    @Test func qaPasswordCheckWritesNothing() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let m = build(["/x/Bumpbar", "--qa-password-check"], [:], dir: dir)
        await m.checkNow()
        await m.updateAll()
        #expect(!written(dir))
    }

    @Test func qaOpenWritesNothing() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let m = build(["/x/Bumpbar", "--qa-open", "settings"], [:], dir: dir)
        await m.checkNow()
        await m.updateAll()
        #expect(!written(dir))
    }

    @Test func demoItemsWriteNothing() async {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let m = build(["/x/Bumpbar"], ["BUMPBAR_DEMO_ITEMS": "40"], dir: dir)
        await m.checkNow()
        await m.updateAll()
        #expect(!written(dir))
    }
}

/// `--qa-open` is a QA-only hook: it must trigger on an exact flag plus a known target only, and QA launches must
/// never persist results.
@Suite("QA open hook")
struct QAOpenTests {
    @Test func exactArgumentsOpenTheKnownTargets() {
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "settings"]) == .settings)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "settings-hint"]) == .settingsHint)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "log"]) == .log)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "log-long"]) == .logLong)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "log-switch"]) == .logSwitch)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "log-retry"]) == .logRetry)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "password-preview"]) == .passwordPreview)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "password-wrong"]) == .passwordWrong)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "popover-state=many"]) == .popover(first: .many, then: nil))
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "popover-state=many>empty"]) == .popover(first: .many, then: .empty))
    }

    @Test func nothingElseTriggersIt() {
        #expect(QAOpen.parse([]) == nil)
        #expect(QAOpen.parse(["/x/Bumpbar"]) == nil)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open"]) == nil)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-openx", "settings"]) == nil)
        #expect(QAOpen.parse(["/x/Bumpbar", "qa-open", "settings"]) == nil)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "Settings"]) == nil)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "settings "]) == nil)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "popover-state=nope"]) == nil)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "popover-state=many>nope"]) == nil)
        #expect(QAOpen.parse(["/x/Bumpbar", "--qa-open", "popover-state=many>empty>list"]) == nil)
        #expect(QAOpen.parse(["/x/Bumpbar", "settings", "--qa-open"]) == nil)
        #expect(!QAOpen.isRequested(["/x/Bumpbar", "--qa-open", "bogus"]))
    }

    @Test func qaOpenLaunchesDoNotPersistResults() {
        #expect(!AppServices.persistsResults(arguments: ["/x/Bumpbar", "--qa-open", "settings"], environment: [:]))
        #expect(!AppServices.persistsResults(arguments: ["/x/Bumpbar", "--qa-open", "popover-state=list"], environment: [:]))
        #expect(AppServices.persistsResults(arguments: ["/x/Bumpbar", "--qa-open", "bogus"], environment: [:]))
    }
}
