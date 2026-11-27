import Testing
import SwiftUI
import AppKit
import Foundation
import BumpbarCore
@testable import BumpbarUI

/// Release lookup stub: counts calls, returns `release` (nil = lookup failed).
final class StubReleaseFetcher: ReleaseFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var _release: LatestRelease?
    private var _calls = 0
    init(_ release: LatestRelease? = nil) { _release = release }
    var release: LatestRelease? {
        get { lock.withLock { _release } }
        set { lock.withLock { _release = newValue } }
    }
    var calls: Int { lock.withLock { _calls } }
    func fetchLatest() async -> LatestRelease? { lock.withLock { _calls += 1; return _release } }
}

func githubRelease(_ version: String) -> LatestRelease {
    LatestRelease(version: version, pageURL: URL(string: "https://github.com/comdevx/bumpbar/releases/tag/v\(version)")!)
}

/// Task 10 / D-012: the "new Bumpbar version" banner state, dismissal and the Download action.
@MainActor
struct UpdateNoticeTests {
    func makeModel(fetcher: StubReleaseFetcher?, defaults: UserDefaults = isolatedDefaults(), system: StubSystem = StubSystem(),
                   running: String = "0.1.0") -> AppModel {
        AppModel(checker: StubChecker(), runner: StubUpdater(), system: system, logReader: StubLogReader(),
                 defaults: defaults, now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar,
                 releaseFetcher: fetcher, appVersion: running, currentMacOSVersion: "26.6.2")
    }

    func check(_ m: AppModel) async { await m.checkNow(); await m.waitForReleaseLookup() }

    @Test func showsBannerWhenReleaseIsNewer() async {
        let m = makeModel(fetcher: StubReleaseFetcher(githubRelease("0.2.0")))
        #expect(m.popoverState.update == nil)
        await check(m)
        #expect(m.popoverState.update == UpdateBanner(latest: "0.2.0", current: "0.1.0"))
    }

    @Test(arguments: ["0.1.0", "0.0.9", "0.1", "0.0.10"])
    func hiddenWhenEqualOrOlder(latest: String) async {
        let m = makeModel(fetcher: StubReleaseFetcher(githubRelease(latest)))
        await check(m)
        #expect(m.popoverState.update == nil)
    }

    @Test func numericNotTextComparison() async {
        let m = makeModel(fetcher: StubReleaseFetcher(githubRelease("0.10.0")), running: "0.9.0")
        await check(m)
        #expect(m.popoverState.update?.latest == "0.10.0")
        let older = makeModel(fetcher: StubReleaseFetcher(githubRelease("0.9.0")), running: "0.10.0")
        await check(older)
        #expect(older.popoverState.update == nil)
    }

    @Test func dismissHidesAndPersistsAcrossModels() async {
        let defaults = isolatedDefaults()
        let fetcher = StubReleaseFetcher(githubRelease("0.2.0"))
        let m = makeModel(fetcher: fetcher, defaults: defaults)
        await check(m)
        #expect(m.popoverState.update != nil)
        m.dismissUpdate()
        #expect(m.popoverState.update == nil)
        #expect(defaults.string(forKey: "dismissedAppUpdateVersion") == "0.2.0")

        let again = makeModel(fetcher: fetcher, defaults: defaults)
        await check(again)
        #expect(again.popoverState.update == nil, "a hidden version stays hidden after a relaunch")
    }

    @Test func newerReleaseThanTheDismissedOneShowsAgain() async {
        let defaults = isolatedDefaults()
        let fetcher = StubReleaseFetcher(githubRelease("0.2.0"))
        let m = makeModel(fetcher: fetcher, defaults: defaults)
        await check(m)
        m.dismissUpdate()
        fetcher.release = githubRelease("0.3.0")
        await check(m)
        #expect(m.popoverState.update == UpdateBanner(latest: "0.3.0", current: "0.1.0"))
        let relaunched = makeModel(fetcher: fetcher, defaults: defaults)
        await check(relaunched)
        #expect(relaunched.popoverState.update?.latest == "0.3.0")
    }

    @Test func failedLookupKeepsThePreviousRelease() async {
        let fetcher = StubReleaseFetcher(githubRelease("0.2.0"))
        let m = makeModel(fetcher: fetcher)
        await check(m)
        fetcher.release = nil
        await check(m)
        #expect(fetcher.calls == 2)
        #expect(m.popoverState.update?.latest == "0.2.0")
    }

    @Test func failedLookupWithNothingKnownShowsNothing() async {
        let m = makeModel(fetcher: StubReleaseFetcher(nil))
        await check(m)
        #expect(m.popoverState.update == nil)
    }

    /// The known release is not persisted: without a lookup at launch the banner would vanish after a relaunch
    /// until the next daily check.
    @Test func startingTheScheduleLooksUpTheRelease() async {
        let fetcher = StubReleaseFetcher(githubRelease("0.2.0"))
        let m = makeModel(fetcher: fetcher)
        m.setResults([], checkedAt: Fixtures.date(9, 0))    // not missed: no catch-up check
        await m.startScheduling()
        await m.waitForReleaseLookup()
        #expect(fetcher.calls == 1)
        #expect(m.popoverState.update?.latest == "0.2.0")
    }

    @Test func everyCheckLooksUpTheRelease() async {
        let fetcher = StubReleaseFetcher(githubRelease("0.1.0"))
        let m = makeModel(fetcher: fetcher)
        await check(m)
        await check(m)
        await m.scheduledRunFired(); await m.waitForReleaseLookup()
        #expect(fetcher.calls == 3, "manual and scheduled checks both look up")
    }

    @Test func checkDoesNotWaitForTheLookup() async {
        final class Slow: ReleaseFetching, @unchecked Sendable {
            func fetchLatest() async -> LatestRelease? { try? await Task.sleep(for: .seconds(30)); return nil }
        }
        let m = AppModel(checker: StubChecker(), runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                         defaults: isolatedDefaults(), now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar,
                         releaseFetcher: Slow(), appVersion: "0.1.0")
        let start = Date()
        await m.checkNow()
        #expect(Date().timeIntervalSince(start) < 5, "check must finish while the lookup is still pending")
        #expect(m.lastChecked != nil)
    }

    @Test func noFetcherMeansNoBanner() async {
        let m = makeModel(fetcher: nil)
        await check(m)
        #expect(m.popoverState.update == nil)
    }

    @Test func downloadOpensTheReleasePage() async {
        let system = StubSystem()
        let m = makeModel(fetcher: StubReleaseFetcher(githubRelease("0.2.0")), system: system)
        await check(m)
        m.actions().downloadUpdate()
        #expect(system.calls == ["url:https://github.com/comdevx/bumpbar/releases/tag/v0.2.0"])
    }

    @Test func downloadWithoutABannerOpensNothing() async {
        let system = StubSystem()
        let m = makeModel(fetcher: StubReleaseFetcher(githubRelease("0.1.0")), system: system)
        await check(m)
        m.downloadUpdate()
        #expect(system.calls.isEmpty)
    }

    @Test func downloadNeverOpensAForeignURL() async {
        let system = StubSystem()
        let m = makeModel(fetcher: StubReleaseFetcher(LatestRelease(version: "0.2.0", pageURL: URL(string: "https://evil.example/x")!)), system: system)
        await check(m)
        m.downloadUpdate()
        #expect(system.calls.isEmpty)
    }

    @Test func dismissActionHidesTheBanner() async {
        let m = makeModel(fetcher: StubReleaseFetcher(githubRelease("0.2.0")))
        await check(m)
        m.actions().dismissUpdate()
        #expect(m.popoverState.update == nil)
    }
}

/// Frame 11C: the popover always shows a version line unless the banner is shown.
@MainActor
struct VersionLineTests {
    func model(fetcher: StubReleaseFetcher?, defaults: UserDefaults = isolatedDefaults(), running: String = "0.2.0") -> AppModel {
        AppModel(checker: StubChecker(), runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                 defaults: defaults, now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar,
                 releaseFetcher: fetcher, appVersion: running, currentMacOSVersion: "26.6.2")
    }
    func check(_ m: AppModel) async { await m.checkNow(); await m.waitForReleaseLookup() }

    @Test func latestAfterASuccessfulLookupWithEqualVersion() async {
        let m = model(fetcher: StubReleaseFetcher(githubRelease("0.2.0")))
        await check(m)
        #expect(m.popoverState.versionLine == .latest("0.2.0"))
        #expect(m.popoverState.update == nil)
    }

    @Test func latestWhenTheKnownReleaseIsOlder() async {
        let m = model(fetcher: StubReleaseFetcher(githubRelease("0.1.0")))
        await check(m)
        #expect(m.popoverState.versionLine == .latest("0.2.0"))
    }

    @Test func plainBeforeAnyLookup() {
        #expect(model(fetcher: StubReleaseFetcher(githubRelease("0.2.0"))).popoverState.versionLine == .plain("0.2.0"))
    }

    @Test func plainAfterAFailedFirstLookup() async {
        let m = model(fetcher: StubReleaseFetcher(nil))
        await check(m)
        #expect(m.popoverState.versionLine == .plain("0.2.0"))
    }

    @Test func plainWithNoFetcher() async {
        let m = model(fetcher: nil)
        await check(m)
        #expect(m.popoverState.versionLine == .plain("0.2.0"))
    }

    @Test func bannerReplacesTheLine() async {
        let m = model(fetcher: StubReleaseFetcher(githubRelease("0.3.0")))
        await check(m)
        #expect(m.popoverState.update != nil)
        #expect(m.popoverState.versionLine == .none)
    }

    @Test func plainAfterDismissingANewerRelease() async {
        let m = model(fetcher: StubReleaseFetcher(githubRelease("0.3.0")))
        await check(m)
        m.dismissUpdate()
        #expect(m.popoverState.update == nil)
        #expect(m.popoverState.versionLine == .plain("0.2.0"))
    }

    @Test func failedLookupAfterASuccessfulOneKeepsLatest() async {
        let fetcher = StubReleaseFetcher(githubRelease("0.2.0"))
        let m = model(fetcher: fetcher)
        await check(m)
        fetcher.release = nil
        await check(m)
        #expect(m.popoverState.versionLine == .latest("0.2.0"))
    }

    @Test func lineIsPresentInEmptyAndRunStates() async {
        let m = model(fetcher: StubReleaseFetcher(githubRelease("0.2.0")))
        await check(m)
        #expect(m.popoverState.mode == .empty)
        #expect(m.popoverState.versionLine == .latest("0.2.0"))
        let running = Fixtures.updating()
        #expect(running.mode == .running)
        #expect(running.versionLine == .latest("0.2.0"))
        #expect(Fixtures.many().versionLine == .latest("0.2.0"))
        #expect(Fixtures.populated().versionLine == .latest("0.2.0"))
    }

    @Test func qaStatesShowThePlainLine() {
        let m = model(fetcher: nil, running: "0.1.0")
        m.qaApply(.list)
        #expect(m.popoverState.versionLine == .plain("0.1.0"))
    }
}

/// Which launch modes get the GitHub lookup: QA and demo launches must make no network request.
@MainActor
@Suite("Release lookup wiring by launch mode")
struct ReleaseLookupWiringTests {
    func build(_ arguments: [String], _ environment: [String: String], fetcher: StubReleaseFetcher) -> AppModel {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bumpbar-wiring-\(UUID().uuidString)")
        return AppServices.makeModel(arguments: arguments, environment: environment,
                                     checker: StubChecker(), runner: StubUpdater(),
                                     defaults: isolatedDefaults(), notifier: nil, resultsStore: ResultsStore(directory: dir),
                                     runStateStore: nil, releaseFetcher: fetcher, loginItem: nil)
    }

    func lookups(_ arguments: [String], _ environment: [String: String] = [:]) async -> Int {
        let fetcher = StubReleaseFetcher(githubRelease("9.9.9"))
        let m = build(arguments, environment, fetcher: fetcher)
        await m.checkNow(); await m.waitForReleaseLookup()
        return fetcher.calls
    }

    @Test func normalLaunchLooksUpTheRelease() async { #expect(await lookups(["/x/Bumpbar"]) == 1) }
    @Test func qaOpenMakesNoRequest() async { #expect(await lookups(["/x/Bumpbar", "--qa-open", "popover-state=selfupdate"]) == 0) }
    @Test func qaPasswordCheckMakesNoRequest() async { #expect(await lookups(["/x/Bumpbar", "--qa-password-check"]) == 0) }
    @Test func demoLaunchMakesNoRequest() async { #expect(await lookups(["/x/Bumpbar"], ["BUMPBAR_DEMO_ITEMS": "3"]) == 0) }

    @Test func qaStateSelfupdateParsesAndShowsTheBanner() {
        #expect(QAOpen.parse(["x", "--qa-open", "popover-state=selfupdate"]) == .popover(first: .selfupdate, then: nil))
        let m = AppModel(checker: StubChecker(), runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                         defaults: isolatedDefaults(), now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar)
        m.qaApply(.selfupdate)
        #expect(m.popoverState.update == UpdateBanner(latest: "0.2.0", current: "0.1.0"))
        #expect(m.popoverState.mode == .empty)
        m.qaApply(.list)
        #expect(m.popoverState.update == nil, "the next QA state replaces the banner")
    }
}

/// The hosting window follows the banner appearing and disappearing, like it follows the list (task 8).
@MainActor
struct UpdateBannerWindowFitTests {
    @Test func windowGrowsWhenTheBannerAppearsAndShrinksAfterDismiss() async {
        let fetcher = StubReleaseFetcher(githubRelease("0.2.0"))
        let model = AppModel(checker: StubChecker(), runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                             defaults: isolatedDefaults(), now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar,
                             releaseFetcher: fetcher, appVersion: "0.1.0")
        model.setResults([], checkedAt: Fixtures.date(9, 0))
        let window = await WindowFitTests.hostedWindow(model)
        defer { window.orderOut(nil) }
        let plain = PopoverHeightTests.naturalHeight(Fixtures.empty())
        let withBanner = PopoverHeightTests.naturalHeight(Fixtures.selfUpdate())
        #expect(withBanner > plain + 25, "banner adds its height to the content (\(plain) -> \(withBanner))")
        await WindowFitTests.settle(window, until: { abs(window.frame.height - plain) < 2 })
        #expect(abs(window.frame.height - plain) < 2, "window \(window.frame.height) vs content \(plain) before the banner")
        let top = window.frame.maxY

        await model.checkNow(); await model.waitForReleaseLookup()
        await WindowFitTests.settle(window, until: { abs(window.frame.height - withBanner) < 2 })
        #expect(abs(window.frame.height - withBanner) < 2, "window should grow to \(withBanner), is \(window.frame.height)")
        #expect(abs(window.frame.maxY - top) < 0.5, "top edge moved")

        model.dismissUpdate()
        await WindowFitTests.settle(window, until: { abs(window.frame.height - plain) < 2 })
        #expect(abs(window.frame.height - plain) < 2, "window should shrink back to \(plain), is \(window.frame.height)")
        #expect(abs(window.frame.maxY - top) < 0.5, "top edge moved")
    }
}
