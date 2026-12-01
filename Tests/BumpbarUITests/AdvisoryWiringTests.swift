import Testing
import Foundation
import BumpbarCore
@testable import BumpbarUI

/// Advisory transport stub: counts calls, answers by closure (throw = failed lookup).
final class StubAdvisoryTransport: AdvisoryFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [AdvisoryEndpoint] = []
    private var _handler: @Sendable (AdvisoryEndpoint) throws -> Data
    init(_ handler: @escaping @Sendable (AdvisoryEndpoint) throws -> Data) { _handler = handler }
    var handler: @Sendable (AdvisoryEndpoint) throws -> Data {
        get { lock.withLock { _handler } }
        set { lock.withLock { _handler = newValue } }
    }
    var calls: [AdvisoryEndpoint] { lock.withLock { _calls } }
    func fetch(_ endpoint: AdvisoryEndpoint) async throws -> Data {
        lock.withLock { _calls.append(endpoint) }
        return try handler(endpoint)
    }
}

/// Bulk answer for `next` below 14.2.0 (high) and `serve` below 7.0.0 (critical).
private let bulkAnswer = Data("""
{"next":[{"url":"https://github.com/advisories/GHSA-3fx5-fwvr-xrjg","title":"Next bug","severity":"high","vulnerable_versions":"<14.2.0"}],
 "serve":[{"url":"https://github.com/advisories/GHSA-35jh-r3h4-6jhm","title":"Serve bug","severity":"critical","vulnerable_versions":"<7.0.0"}]}
""".utf8)

private func npm(_ name: String, _ current: String, _ latest: String) -> UpdateItem {
    UpdateItem(source: .npm, name: name, currentVersion: current, latestVersion: latest)
}

/// Task 16 phase 1: the advisory lookup runs inside the check, enriches items, feeds the notification copy.
@MainActor
struct AdvisoryWiringTests {
    func model(checker: StubChecker, transport: StubAdvisoryTransport?, notifier: StubNotifier? = nil, store: NotifiedAdvisoryStore? = nil,
               resultsStore: ResultsStore? = nil, defaults: UserDefaults = isolatedDefaults()) -> AppModel {
        AppModel(checker: checker, runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                 defaults: defaults, now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar,
                 notifier: notifier, resultsStore: resultsStore, advisoryFetcher: transport, notifiedStore: store)
    }

    func tempDir() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("bumpbar-adv-\(UUID().uuidString)") }

    @Test func checkEnrichesItemsAfterTheSources() async {
        let checker = StubChecker([SourceResult(target: .npm, items: [npm("next", "13.1.2", "16.4.6"), npm("other", "1.0.0", "1.1.0")])])
        let transport = StubAdvisoryTransport { _ in bulkAnswer }
        let m = model(checker: checker, transport: transport)
        await m.checkNow()
        let items = m.results[.npm]?.items ?? []
        #expect(items.first { $0.name == "next" }?.advisories.map(\.id) == ["GHSA-3fx5-fwvr-xrjg"])
        #expect(items.first { $0.name == "other" }?.advisories.isEmpty == true)
        #expect(checker.requested.count == 1)
        #expect(transport.calls.count == 1, "one bulk POST for every npm/pnpm item")
    }

    @Test func advisoriesSurviveARelaunchThroughLastResults() async {
        let dir = tempDir()
        let checker = StubChecker([SourceResult(target: .npm, items: [npm("next", "13.1.2", "16.4.6")])])
        let m = model(checker: checker, transport: StubAdvisoryTransport { _ in bulkAnswer }, resultsStore: ResultsStore(directory: dir))
        await m.checkNow()
        let relaunched = model(checker: StubChecker(), transport: nil, resultsStore: ResultsStore(directory: dir))
        relaunched.restoreAtLaunch()
        #expect(relaunched.results[.npm]?.items.first?.advisories.map(\.id) == ["GHSA-3fx5-fwvr-xrjg"])
    }

    @Test func failedLookupKeepsPreviousAdvisoriesAndNeverFailsTheSource() async {
        let checker = StubChecker([SourceResult(target: .npm, items: [npm("next", "13.1.2", "16.4.6")])])
        let transport = StubAdvisoryTransport { _ in bulkAnswer }
        let m = model(checker: checker, transport: transport)
        await m.checkNow()
        transport.handler = { _ in throw AdvisoryFetchError.rateLimited }
        await m.checkNow()
        #expect(m.results[.npm]?.status == .ok)
        #expect(m.results[.npm]?.items.first?.advisories.map(\.id) == ["GHSA-3fx5-fwvr-xrjg"], "kept")
        checker.results = [SourceResult(target: .npm, items: [npm("next", "13.1.2", "16.5.0")])]
        await m.checkNow()
        #expect(m.results[.npm]?.items.first?.advisories.isEmpty == true, "offered version changed and lookup failed: none")
        #expect(m.results[.npm]?.status == .ok)
    }

    @Test func noFetcherMeansNoAdvisoryButAChecksStillWorks() async {
        let m = model(checker: StubChecker([SourceResult(target: .npm, items: [npm("next", "13.1.2", "16.4.6")])]), transport: nil)
        await m.checkNow()
        #expect(m.results[.npm]?.items.count == 1 && m.results[.npm]?.items.first?.advisories.isEmpty == true)
    }

    // MARK: notification

    @Test func notificationLeadsWithSecurityFixes() async {
        let notifier = StubNotifier()
        let items = [npm("next", "13.1.2", "16.4.6"), npm("serve", "6.0.0", "7.1.0")] + (1...3).map { npm("o\($0)", "1.0.0", "1.1.0") }
        let m = model(checker: StubChecker([SourceResult(target: .npm, items: items)]), transport: StubAdvisoryTransport { _ in bulkAnswer }, notifier: notifier)
        await m.checkNow()
        #expect(notifier.posted.count == 1)
        #expect(notifier.posted.first?.title == "2 security fixes")
        #expect(notifier.posted.first?.body == "serve, next · 3 other updates", "critical before high")
    }

    @Test func eachAdvisoryIsNotifiedOnceAcrossChecks() async {
        let notifier = StubNotifier()
        let checker = StubChecker([SourceResult(target: .npm, items: [npm("next", "13.1.2", "16.4.6")])])
        let m = model(checker: checker, transport: StubAdvisoryTransport { _ in bulkAnswer }, notifier: notifier)
        await m.checkNow()
        await m.checkNow()
        #expect(notifier.posted.map(\.title) == ["1 security fix"], "second check: nothing new, no notification")
        checker.results = [SourceResult(target: .npm, items: [npm("next", "13.1.2", "16.4.6"), npm("fresh", "1.0.0", "1.1.0")])]
        await m.checkNow()
        #expect(notifier.posted.map(\.title) == ["1 security fix", "1 new update"], "a plain new update uses the normal copy")
    }

    @Test func onceAcrossARelaunch() async {
        let dir = tempDir()
        let results = [SourceResult(target: .npm, items: [npm("next", "13.1.2", "16.4.6")])]
        let first = StubNotifier()
        let m1 = model(checker: StubChecker(results), transport: StubAdvisoryTransport { _ in bulkAnswer }, notifier: first, store: NotifiedAdvisoryStore(directory: dir),
                       resultsStore: ResultsStore(directory: dir))
        await m1.checkNow()
        #expect(first.posted.count == 1)
        #expect(NotifiedAdvisoryStore(directory: dir).load() == ["npm:next|GHSA-3fx5-fwvr-xrjg"])
        let second = StubNotifier()
        let m2 = model(checker: StubChecker(results), transport: StubAdvisoryTransport { _ in bulkAnswer }, notifier: second, store: NotifiedAdvisoryStore(directory: dir),
                       resultsStore: ResultsStore(directory: dir))
        m2.restoreAtLaunch()    // like a real launch: the last results are known, so the item is not "new"
        await m2.checkNow()
        #expect(second.posted.isEmpty, "a relaunch does not announce it again")
    }

    @Test func notifyToggleOffPostsNothingAndKeepsTheAdvisoryUnannounced() async {
        let notifier = StubNotifier()
        let dir = tempDir()
        let m = model(checker: StubChecker([SourceResult(target: .npm, items: [npm("next", "13.1.2", "16.4.6")])]),
                      transport: StubAdvisoryTransport { _ in bulkAnswer }, notifier: notifier, store: NotifiedAdvisoryStore(directory: dir))
        m.notifyOnNew = false
        await m.checkNow()
        #expect(notifier.posted.isEmpty)
        #expect(NotifiedAdvisoryStore(directory: dir).load().isEmpty)
        m.notifyOnNew = true
        await m.checkNow()
        #expect(notifier.posted.map(\.title) == ["1 security fix"])
    }

    @Test func macOSSecurityOnlyReleaseNotifiesOnceByLabel() async {
        let notifier = StubNotifier()
        let mac = UpdateItem(source: .macOS, name: "macOS26.6.1-a", displayName: "macOS Tahoe 26.6.1 (a)", currentVersion: nil,
                             latestVersion: "26.6.1 (a)", notifyOnly: .macOS, securityOnlyRelease: true)
        let m = model(checker: StubChecker([SourceResult(target: .macOS, items: [mac])]), transport: nil, notifier: notifier)
        await m.checkNow(); await m.checkNow()
        #expect(notifier.posted.map(\.title) == ["Security-only macOS release"])
    }

    @Test func withoutAdvisoriesTheExistingCopyIsUsed() async {
        let notifier = StubNotifier()
        let m = model(checker: StubChecker([SourceResult(target: .npm, items: [npm("a", "1.0.0", "1.1.0"), npm("b", "1.0.0", "1.1.0")])]),
                      transport: StubAdvisoryTransport { _ in Data("{}".utf8) }, notifier: notifier)
        await m.checkNow()
        #expect(notifier.posted.first?.title == "2 new updates" && notifier.posted.first?.body == "a, b")
    }
}

/// Blocks every request until `open()` (the check sits in the advisory phase meanwhile).
final class GatedAdvisoryTransport: AdvisoryFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var _calls = 0
    var calls: Int { lock.withLock { _calls } }
    func open() { lock.withLock { isOpen = true } }
    func fetch(_ endpoint: AdvisoryEndpoint) async throws -> Data {
        lock.withLock { _calls += 1 }
        while !lock.withLock({ isOpen }) { try await Task.sleep(for: .milliseconds(5)) }
        return Data("{}".utf8)
    }
}

/// M3: while advisories are looked up the subtitle must not blame the last source.
@MainActor
struct AdvisoryPhaseSubtitleTests {
    @Test func subtitleNamesTheAdvisoryPhaseThenGoesBack() async {
        let transport = GatedAdvisoryTransport()
        let m = AppModel(checker: StubChecker([SourceResult(target: .npm, items: [npm("next", "13.1.2", "16.4.6")])]),
                         runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                         defaults: isolatedDefaults(), now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar,
                         advisoryFetcher: transport)
        let check = Task { await m.checkNow() }
        for _ in 0..<400 where transport.calls == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(transport.calls == 1, "the lookup started")
        #expect(m.isChecking)
        #expect(m.popoverState.subtitle == "Checking security advisories…", "was: \(m.popoverState.subtitle)")
        transport.open()
        await check.value
        #expect(!m.isChecking)
        #expect(!m.popoverState.subtitle.contains("security advisories"))
    }

    @Test func sourceChecksStillShowTheSourceName() async {
        let m = AppModel(checker: StubChecker([SourceResult(target: .npm, items: [])]), runner: StubUpdater(), system: StubSystem(),
                         logReader: StubLogReader(), defaults: isolatedDefaults(), now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar)
        m.qaApply(.checking)
        #expect(m.popoverState.subtitle.hasPrefix("Checking "))
        #expect(!m.popoverState.subtitle.contains("security advisories"))
    }
}

/// Which launch modes get the advisory lookup: QA and demo launches must make no request (wired like the release fetcher).
@MainActor
@Suite("Advisory lookup wiring by launch mode")
struct AdvisoryLookupWiringTests {
    func calls(_ arguments: [String], _ environment: [String: String] = [:]) async -> (calls: Int, notified: Bool) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bumpbar-adv-wiring-\(UUID().uuidString)")
        let transport = StubAdvisoryTransport { _ in bulkAnswer }
        let notifier = StubNotifier()
        let m = AppServices.makeModel(arguments: arguments, environment: environment,
                                      // The security-only macOS item needs no network: it makes a notification, which writes the store.
                                      checker: StubChecker([SourceResult(target: .npm, items: [npm("next", "13.1.2", "16.4.6")]),
                                                            SourceResult(target: .macOS, items: [UpdateItem(source: .macOS, name: "macOS26.6.1-a", currentVersion: nil,
                                                                latestVersion: "26.6.1 (a)", notifyOnly: .macOS, securityOnlyRelease: true)])]),
                                      runner: StubUpdater(), defaults: isolatedDefaults(), notifier: notifier,
                                      resultsStore: ResultsStore(directory: dir), runStateStore: nil,
                                      advisoryFetcher: transport, notifiedStore: NotifiedAdvisoryStore(directory: dir), loginItem: nil)
        await m.checkNow()
        return (transport.calls.count, FileManager.default.fileExists(atPath: NotifiedAdvisoryStore(directory: dir).fileURL.path))
    }

    @Test func normalLaunchLooksUpAdvisoriesAndPersistsNotifiedIds() async {
        let r = await calls(["/x/Bumpbar"])
        #expect(r.calls == 1 && r.notified)
    }
    @Test func qaOpenMakesNoRequest() async {
        let r = await calls(["/x/Bumpbar", "--qa-open", "popover-state=selfupdate"])
        #expect(r.calls == 0 && !r.notified)
    }
    @Test func qaPasswordCheckMakesNoRequest() async { #expect(await calls(["/x/Bumpbar", "--qa-password-check"]).calls == 0) }
    @Test func demoLaunchMakesNoRequest() async {
        let r = await calls(["/x/Bumpbar"], ["BUMPBAR_DEMO_ITEMS": "3"])
        #expect(r.calls == 0 && !r.notified)
    }
}
