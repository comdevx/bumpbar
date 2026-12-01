import Testing
import SwiftUI
import AppKit
import BumpbarCore
@testable import BumpbarUI

/// Task 16 phase 2: the "Security fixes" group, the capsule, the inline details, their open/close rules and the links.
/// Every control is driven through the real model handlers (`PopoverActions` built by `AppModel.actions`).
@MainActor
struct SecurityUITests {
    static let mac = "26.6.2"

    func model(_ results: [SourceResult], system: StubSystem = StubSystem(), updater: StubUpdater = StubUpdater(),
               defaults: UserDefaults = isolatedDefaults()) -> AppModel {
        let m = AppModel(checker: StubChecker(results), runner: updater, system: system, logReader: StubLogReader(),
                         defaults: defaults, now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar, currentMacOSVersion: Self.mac)
        m.setResults(results, checkedAt: Fixtures.date(9, 0))
        return m
    }

    func group(_ m: AppModel, _ id: String) -> GroupState? { m.popoverState.groups.first { $0.id == id } }
    func securityRows(_ m: AppModel) -> [RowState] { group(m, AppModel.securityGroupID)?.rows ?? [] }

    // MARK: Grouping, sort, counts, filter

    @Test func securityGroupIsFirstAndSortedBySeverityThenName() {
        let m = model(QAFixtures.securityMany)
        let g = m.popoverState.groups
        #expect(g.first?.id == "security" && g.first?.isSecurity == true && g.first?.title == "Security fixes")
        #expect(g.dropFirst().allSatisfy { !$0.isSecurity })
        #expect(securityRows(m).map(\.name) == ["next", "serve", "macOS Tahoe 26.6.1 (a)"])
        // Same severity: by name, case-insensitive; critical before high before macOS.
        let b = UpdateItem(source: .npm, name: "bravo", currentVersion: "1.0.0", latestVersion: "1.0.1", advisories: [QAFixtures.advisory("CVE-2025-00002", .high, "b")])
        let a = UpdateItem(source: .npm, name: "Alpha", currentVersion: "1.0.0", latestVersion: "1.0.1", advisories: [QAFixtures.advisory("CVE-2025-00001", .high, "a")])
        let z = UpdateItem(source: .pnpm, name: "zed", currentVersion: "1.0.0", latestVersion: "2.0.0", notifyOnly: .major, advisories: [QAFixtures.advisory("CVE-2025-00003", .critical, "z")])
        let m2 = model([target(.npm, [b, a]), target(.pnpm, [z]), target(.macOS, [QAFixtures.macSecurity])])
        #expect(securityRows(m2).map(\.name) == ["zed", "Alpha", "bravo", "macOS Tahoe 26.6.1 (a)"])
    }

    @Test func noSecurityGroupWhenNothingEarnsTheBadge() {
        let m = model(QAFixtures.populated)
        #expect(m.popoverState.groups.allSatisfy { !$0.isSecurity })
        // A low advisory on the item never earns the badge.
        let low = UpdateItem(source: .npm, name: "x", currentVersion: "1.0.0", latestVersion: "1.0.1", advisories: [QAFixtures.advisory("CVE-2025-00009", .low, "l")])
        #expect(model([target(.npm, [low])]).popoverState.groups.allSatisfy { !$0.isSecurity })
    }

    @Test func sourceGroupCountsDropByTheMovedRowsAndMajorsLeaveTheMajorRow() {
        let m = model(QAFixtures.security)
        let npm = group(m, String(UpdateGroup.npm.rawValue))!
        // npm had 6 items: next (security major), serve (security), 3 safe and the npm major.
        #expect(npm.count == 4)
        #expect(npm.major?.count == 1 && npm.major?.rows.isEmpty == true)
        #expect(npm.rows.map(\.name) == ["@playwright/mcp", "firebase-tools", "playwright"])
        #expect(group(m, "security")?.count == 2)
        #expect(m.popoverState.groups.map(\.title) == ["Security fixes", "Homebrew", "npm global", "Rust / uv", "macOS"])
        // A source group that only held security rows disappears.
        let onlyMac = model([target(.macOS, [QAFixtures.macSecurity])])
        #expect(onlyMac.popoverState.groups.map(\.title) == ["Security fixes"])
    }

    @Test func securityGroupHasNoGroupActionAndIsNeverCollapsedOrTruncated() {
        let m = model(QAFixtures.securityMany)   // 37 updates: compact mode, collapsible groups
        #expect(m.showsFilter)
        for g in [UpdateGroup.homebrew, .appStore, .pnpm, .rustUv, .macOS] { m.toggleGroup(String(g.rawValue)) }
        let sec = group(m, "security")!
        #expect(sec.link == nil && sec.collapsed == nil && sec.more == nil && sec.major == nil)
        #expect(sec.rows.count == 3)
        // Seven security rows: more than the "Show N more" limit of five, all of them shown.
        let many = (1...7).map { UpdateItem(source: .npm, name: "pkg\($0)", currentVersion: "1.0.0", latestVersion: "1.0.1",
                                            advisories: [QAFixtures.advisory("CVE-2025-1000\($0)", .high, "s")]) }
        let filler = (1...12).map { UpdateItem(source: .homebrewFormula, name: "f\($0)", currentVersion: "1.0", latestVersion: "1.1") }
        let m2 = model([target(.npm, many), target(.homebrew, filler)])
        #expect(m2.showsFilter)
        let s2 = group(m2, "security")!
        #expect(s2.rows.count == 7 && s2.more == nil && s2.collapsed == nil)
    }

    @Test func filterAppliesToTheSecurityGroup() {
        let m = model(QAFixtures.securityMany)
        m.filterText = "serve"
        #expect(securityRows(m).map(\.name) == ["serve"])
        m.filterText = "zzz-nothing"
        #expect(m.popoverState.groups.isEmpty)
        m.filterText = "formula1"
        #expect(group(m, "security") == nil)
        #expect(group(m, String(UpdateGroup.homebrew.rawValue)) != nil)
    }

    // MARK: Row content

    @Test func securityRowContent() {
        let m = model(QAFixtures.securityMany)
        let rows = securityRows(m)
        let next = rows[0], serve = rows[1], mac = rows[2]
        #expect(next.security?.level == .critical && serve.security?.level == .high && mac.security?.level == .macOS)
        // Single badge slot: MAJOR / RESTART never appear next to the capsule.
        #expect(next.tags.isEmpty && serve.tags.isEmpty && mac.tags.isEmpty)
        // The version line names the source; majors say "major"; the macOS row has no prefix.
        #expect(next.sourcePrefix == "npm" && next.from == "13.1.2" && next.to == "16.4.6" && next.extra == "major")
        #expect(serve.sourcePrefix == "npm" && serve.extra == nil)
        #expect(mac.sourcePrefix == nil && mac.from == "26.6.1" && mac.to == "26.6.1 (a)" && mac.extra == nil)
        // Row actions stay what they were: major single Update + copy icon, safe Update, macOS Software Update.
        #expect(next.trailing == .copyAndUpdate && serve.trailing == .update && mac.trailing == .openSoftwareUpdate)
        // Advisories: primary id, severity, summary.
        #expect(next.security?.advisories.map(\.id) == ["CVE-2025-29927", "CVE-2024-46982", "GHSA-7gfc-8cq8-jh5f"])
        #expect(next.security?.advisories.map(\.severity) == [.critical, .high, .high])
        #expect(mac.security?.advisories.isEmpty == true)
    }

    @Test func nonSecurityRowsHaveNoSecurityInfoAndRestartIsAGreyTag() {
        let m = model(QAFixtures.populated)
        for g in m.popoverState.groups { for r in g.rows + (g.major?.rows ?? []) { #expect(r.security == nil) } }
        let mac = group(m, String(UpdateGroup.macOS.rawValue))!.rows
        #expect(mac.first?.tags == [.restart] && mac.allSatisfy { $0.trailing == .openSoftwareUpdate })
    }

    @Test func accessibilityLabels() {
        #expect(SecurityInfo(level: .critical, advisories: Array(repeating: AdvisoryLine(id: "CVE-2025-00001", severity: .critical, summary: ""), count: 3)).accessibilityLabel
                == "Critical security fix, 3 vulnerabilities. Show details.")
        #expect(SecurityInfo(level: .high, advisories: [AdvisoryLine(id: "CVE-2025-00001", severity: .high, summary: "")]).accessibilityLabel
                == "High security fix, 1 vulnerability. Show details.")
        #expect(SecurityInfo(level: .macOS).accessibilityLabel == "Security-only release. Show details.")
        #expect(SecurityInfo(level: .macOS, open: true).accessibilityLabel == "Security-only release. Hide details.")
    }

    @Test func footerNoteSaysAsksForOnePasswordItem() {
        #expect(model([target(.homebrew, [Fixtures.zerotier, Fixtures.flutter])]).footerNote == "1 asks for password")
        #expect(model([target(.homebrew, [Fixtures.zerotier]), target(.appStore, [Fixtures.telegram])]).footerNote == "2 ask for password")
    }

    @Test func updateGroupRunsOnlyTheRowsVisibleInThatGroup() async {
        let updater = StubUpdater()
        let m = model(QAFixtures.security, updater: updater)
        let npmID = String(UpdateGroup.npm.rawValue)
            await m.updateGroup(npmID)
        let ran = updater.ranItems.flatMap { $0 }.map(\.id)
        #expect(!ran.isEmpty)
        #expect(!ran.contains(QAFixtures.serveSecurity.id), "moved security row must not run with its source group")
        #expect(ran.contains(QAFixtures.firebase.id))
        // The security row still runs through its own Update and through Update all.
        let u2 = StubUpdater(); let m2 = model(QAFixtures.security, updater: u2)
        await m2.update(itemID: QAFixtures.serveSecurity.id)
        #expect(u2.ranItems.flatMap { $0 }.map(\.id) == [QAFixtures.serveSecurity.id])
        let u3 = StubUpdater(); let m3 = model(QAFixtures.security, updater: u3)
        await m3.updateAll()
        #expect(u3.ranItems.flatMap { $0 }.map(\.id).contains(QAFixtures.serveSecurity.id))
    }

    // MARK: Open / close rules (through the real PopoverActions)

    @Test func rowToggleOpensAndClosesTheDetails() {
        let m = model(QAFixtures.security)
        let a = m.actions()
        let id = QAFixtures.nextSecurity.id
        #expect(securityRows(m).allSatisfy { $0.security?.open == false })
        a.toggleDetails(id)
        #expect(securityRows(m).first { $0.id == id }?.security?.open == true)
        a.toggleDetails(id)
        #expect(securityRows(m).allSatisfy { $0.security?.open == false })
    }

    @Test func onlyOneRowIsOpenAtATime() {
        let m = model(QAFixtures.securityMacos)
        let a = m.actions()
        a.toggleDetails(QAFixtures.serveSecurity.id)
        a.toggleDetails(QAFixtures.macSecurity.id)
        #expect(securityRows(m).filter { $0.security?.open == true }.map(\.id) == [QAFixtures.macSecurity.id])
    }

    @Test func detailsAreNotPersistedAndIgnoreUnknownRows() {
        let defaults = isolatedDefaults()
        let m = model(QAFixtures.security, defaults: defaults)
        m.actions().toggleDetails(QAFixtures.nextSecurity.id)
        #expect(m.openDetailsID != nil)
        let again = model(QAFixtures.security, defaults: defaults)
        #expect(again.openDetailsID == nil)
        m.actions().toggleDetails(QAFixtures.playwright.id)       // not a security row
        m.actions().toggleDetails("nope")
        #expect(m.openDetailsID == QAFixtures.nextSecurity.id)
    }

    @Test func closingThePopoverClosesTheDetails() {
        let m = model(QAFixtures.security)
        m.actions().toggleDetails(QAFixtures.nextSecurity.id)
        m.popoverClosed()
        #expect(m.openDetailsID == nil && securityRows(m).allSatisfy { $0.security?.open == false })
    }

    /// The row leaves the results (what a finished update does to it): its open details close, another row's stay open.
    /// A run itself cannot reach this path (start() clears the details and toggling is refused while a run shows).
    @Test func detailsCloseWhenTheRowLeavesTheResultsButOthersStayOpen() async {
        func without(_ id: String) -> [SourceResult] {
            QAFixtures.security.map { r in SourceResult(target: r.target, items: r.items.filter { $0.id != id }) }
        }
        let m = model(QAFixtures.security)
        m.actions().toggleDetails(QAFixtures.nextSecurity.id)
        m.setResults(without(QAFixtures.serveSecurity.id))                 // another row leaves
        #expect(m.openDetailsID == QAFixtures.nextSecurity.id)
        m.setResults(without(QAFixtures.nextSecurity.id))                  // this row leaves
        #expect(m.openDetailsID == nil)
        #expect(securityRows(m).allSatisfy { $0.security?.open == false })
        // After a real update the row is gone from the list and nothing is open.
        let m2 = model(QAFixtures.security)
        await m2.update(itemID: QAFixtures.serveSecurity.id)
        m2.dismissRun()
        #expect(securityRows(m2).map(\.id) == [QAFixtures.nextSecurity.id] && m2.openDetailsID == nil)
    }

    @Test func detailsCloseWhenANewCheckNoLongerOffersTheRow() async {
        let checker = StubChecker([target(.npm, [QAFixtures.playwright])])
        let m = AppModel(checker: checker, runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                         defaults: isolatedDefaults(), now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar, currentMacOSVersion: Self.mac)
        m.setResults(QAFixtures.security, checkedAt: Fixtures.date(9, 0))
        m.actions().toggleDetails(QAFixtures.nextSecurity.id)
        await m.checkNow()
        #expect(m.openDetailsID == nil)
    }

    @Test func detailsCloseWhenARunStartsAndTheRowsAreStatusRows() async {
        let gate = Gate()
        let updater = StubUpdater()
        updater.script = { u, items in
            let states = RunPlanner.plan(items).map { ItemRunState(item: $0, status: .updating) }
            u.emit(.runStarted(states))
            await gate.wait()
            return RunSummary(items: states.map { ItemRunState(item: $0.item, status: .done) }, stopped: false)
        }
        let m = model(QAFixtures.security, updater: updater)
        m.actions().toggleDetails(QAFixtures.nextSecurity.id)
        let run = Task { await m.update(itemID: QAFixtures.serveSecurity.id) }
        while !m.isRunning { await Task.yield() }
        #expect(m.openDetailsID == nil)
        m.toggleSecurityDetails(QAFixtures.serveSecurity.id)    // a status row of the run does not toggle
        #expect(m.openDetailsID == nil)
        m.toggleSecurityDetails(QAFixtures.nextSecurity.id)     // `next` is not in the run: still opens (16Y-D frame 2)
        #expect(m.openDetailsID == QAFixtures.nextSecurity.id && securityRows(m)[0].security?.open == true)
        m.toggleSecurityDetails(QAFixtures.nextSecurity.id)
        #expect(m.openDetailsID == nil)
        // Run state: the security item sits in the Security fixes group with its status and its capsule, details closed.
        var spins = 0
        while group(m, "security")?.rows.last?.trailing != .status(.updating, canViewLog: false), spins < 2000 { spins += 1; try? await Task.sleep(for: .milliseconds(5)) }
        // 16L-1: `next` is not part of the run: it stays, capsule kept, Update disabled; serve shows its status.
        let sec = group(m, "security")!
        #expect(sec.rows.map(\.id) == [QAFixtures.nextSecurity.id, QAFixtures.serveSecurity.id] && sec.count == 2)
        #expect(sec.rows[0].trailing == .copyAndUpdateDisabled && sec.rows[0].security?.level == .critical && sec.rows[0].security?.open == false)
        #expect(sec.rows[1].security?.level == .high && sec.rows[1].trailing == .status(.updating, canViewLog: false))
        gate.open()
        await run.value
        // Final: serve is Done in the group, next is unchanged; after Done the list has only next, enabled again.
        #expect(group(m, "security")?.rows.map(\.trailing) == [.copyAndUpdateDisabled, .status(.done, canViewLog: false)])
        m.dismissRun()
        #expect(securityRows(m).map(\.id) == [QAFixtures.nextSecurity.id] && securityRows(m)[0].trailing == .copyAndUpdate)
    }

    // MARK: Links and the Software Update action

    @Test func advisoryLinkOpensTheUrlBuiltFromTheValidatedId() {
        let system = StubSystem()
        let m = model(QAFixtures.security, system: system)
        let a = m.actions()
        a.openAdvisory(QAFixtures.nextSecurity.id, "CVE-2025-29927")
        a.openAdvisory(QAFixtures.nextSecurity.id, "GHSA-7gfc-8cq8-jh5f")
        #expect(system.calls == ["url:https://nvd.nist.gov/vuln/detail/CVE-2025-29927", "url:https://github.com/advisories/GHSA-7gfc-8cq8-jh5f"])
    }

    @Test func advisoryLinkIgnoresUnknownItemsAndAdvisories() {
        let system = StubSystem()
        let m = model(QAFixtures.security, system: system)
        m.actions().openAdvisory(QAFixtures.nextSecurity.id, "CVE-2099-99999")     // not an advisory of this item
        m.actions().openAdvisory("npm:nope", "CVE-2025-29927")
        m.actions().openAdvisory(QAFixtures.macSecurity.id, "CVE-2025-29927")
        #expect(system.calls.isEmpty)
    }

    @Test func appleSecurityReleasesLinkOpensApplesPage() {
        let system = StubSystem()
        let m = model(QAFixtures.securityMacos, system: system)
        m.actions().openAppleSecurityReleases()
        #expect(system.calls == ["url:https://support.apple.com/en-us/100100"])
    }

    @Test func softwareUpdateActionOpensSoftwareUpdateAndNeverRuns() {
        let system = StubSystem(); let updater = StubUpdater()
        let m = model(QAFixtures.securityMacos, system: system, updater: updater)
        m.actions().openSoftwareUpdate()
        #expect(system.calls == ["softwareupdate"] && updater.ranItems.isEmpty)
    }

    // MARK: The real hosted popover: details grow the window and collapse back; losing key closes them

    @Test func hostedWindowGrowsWithTheDetailsAndShrinksBackExactly() async {
        let m = Fixtures.model(results: QAFixtures.securityMacos)     // short list: no scrolling (frame 16V)
        let window = await WindowFitTests.hostedWindow(m)
        defer { window.orderOut(nil) }
        let before = window.frame
        m.actions().toggleDetails(QAFixtures.serveSecurity.id)
        await WindowFitTests.settle(window, until: { window.frame.height > before.height + 20 })
        let open = window.frame
        #expect(open.height > before.height + 20, "window must grow (\(before.height) -> \(open.height))")
        #expect(abs(open.maxY - before.maxY) < 0.5, "top edge moved")
        m.actions().toggleDetails(QAFixtures.serveSecurity.id)
        await WindowFitTests.settle(window, until: { abs(window.frame.height - before.height) < 0.5 })
        #expect(abs(window.frame.height - before.height) < 0.5, "must shrink back to \(before.height), is \(window.frame.height)")
        #expect(abs(window.frame.maxY - before.maxY) < 0.5)
    }

    @Test func losingKeyClosesTheDetailsOfTheHostedPopover() async {
        let m = Fixtures.model(results: QAFixtures.security)
        let window = await WindowFitTests.hostedWindow(m)
        defer { window.orderOut(nil) }
        m.actions().toggleDetails(QAFixtures.nextSecurity.id)
        #expect(m.openDetailsID != nil)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        WindowFitTests.settle()
        #expect(m.openDetailsID == nil)
    }

    // MARK: Notification click (task 15 inventory row N1)

    @Test func notificationClickOpensThePopover() {
        let notifier = UserNotifier(registerDelegate: false)
        var opened = 0
        AppServices.wireNotificationClick(notifier) { opened += 1 }
        #expect(opened == 0)
        notifier.handleClick()
        #expect(opened == 1)
    }

    // MARK: Run states of the security list (16L-1/2) and the QA states

    @Test func runningSecurityListKeepsNonRunRowsDisabledAndFailedKeepsItsCapsule() {
        let m = AppModel(checker: StubChecker(), runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                         defaults: isolatedDefaults(), now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar, currentMacOSVersion: Self.mac)
        m.qaApply(.securityRun)
        var sec = group(m, "security")!.rows
        #expect(sec.map(\.name) == ["next", "serve"] && sec[0].trailing == .copyAndUpdateDisabled && sec[1].trailing == .status(.updating, canViewLog: false))
        #expect(m.popoverState.title == "Updating 1 of 8")
        m.qaApply(.securityFailed)
        sec = group(m, "security")!.rows
                #expect(sec[1].trailing == .status(.failed, canViewLog: true))
        #expect(sec[1].security?.level == .high && sec[1].logTail?.contains("EACCES") == true)
        #expect(sec[1].sourcePrefix == "npm", "the version line keeps naming the source during a run (16L)")
        // A status row of the run is not a toggle; a security row outside the run (disabled Update) still is (16Y-D).
        m.toggleSecurityDetails(QAFixtures.serveSecurity.id)
        #expect(m.openDetailsID == nil)
        m.toggleSecurityDetails(QAFixtures.nextSecurity.id)
        #expect(m.openDetailsID == QAFixtures.nextSecurity.id)
        m.toggleSecurityDetails(QAFixtures.nextSecurity.id)
        m.qaApply(.securityAfter)
        #expect(m.popoverState.title == "10 updates available" && securityRows(m).map(\.name) == ["next"] && securityRows(m)[0].trailing == .copyAndUpdate)
    }

    /// 16L: every security row names its source in every run state (and says "major" where it is one).
    @Test func securityRowsKeepSourcePrefixInEveryRunState() {
        let m = AppModel(checker: StubChecker(), runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                         defaults: isolatedDefaults(), now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar, currentMacOSVersion: Self.mac)
        func check(_ label: String) {
            let rows = group(m, "security")?.rows ?? []
            #expect(rows.map(\.name) == ["next", "serve"], "\(label)")
            for r in rows { #expect(r.sourcePrefix == "npm", "\(label): \(r.name) lost its source prefix") }
            #expect(rows[0].extra == "major" && rows[1].extra == nil, "\(label)")
        }
        m.qaApply(.securityRun); check("running (serve updating, next disabled)")
        m.restoreRun(items: [ItemRunState(item: QAFixtures.serveSecurity, status: .queued)], running: true); check("queued")
        m.qaApply(.securityFailed); check("failed")
        m.restoreRun(items: [ItemRunState(item: QAFixtures.serveSecurity, status: .done)], running: false); check("done")
    }

    @Test func qaStatesParseAndSecurityOpenOpensTheCriticalRow() {
        for name in ["security", "security-open", "security-macos", "security-many", "security-run", "security-failed", "security-after"] {
            guard case .popover(let first, nil)? = QAOpen.parse(["Bumpbar", "--qa-open", "popover-state=\(name)"]) else { Issue.record("\(name) not parsed"); continue }
            #expect(first.rawValue == name)
        }
        #expect(QAOpen.parse(["--qa-open", "popover-state=security-bogus"]) == nil)
        let m = AppModel(checker: StubChecker(), runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                         defaults: isolatedDefaults(), now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar, currentMacOSVersion: Self.mac)
        m.qaApply(.securityOpen)
        #expect(m.openDetailsID == QAFixtures.nextSecurity.id)
        #expect(securityRows(m).first { $0.id == QAFixtures.nextSecurity.id }?.security?.open == true)
        m.qaApply(.security)
        #expect(m.openDetailsID == nil)
    }

    // MARK: Leading chevron, indent and unclamped summary (frames 16X-C, 16Y-A..D)

    /// Distinct rects of one measured key from a render (the collector may repeat an entry per layout pass).
    func rects(_ key: String, in state: PopoverState, dark: Bool = false) throws -> [CGRect] {
        let collector = MeasureCollector()
        let root = PopoverView(state: state).environment(\.solidChrome, true).environment(\.snapshotMode, true)
            .environment(\.colorScheme, dark ? .dark : .light).fixedSize(horizontal: false, vertical: true).measureRoot(collector)
        let r = ImageRenderer(content: root); r.scale = 2; r.proposedSize = ProposedViewSize(width: 360, height: nil)
        _ = r.nsImage
        var seen = Set<String>(), out: [CGRect] = []
        for e in collector.entries where e.key == key {
            let k = "\(e.rect.minX.rounded()),\(e.rect.minY.rounded())"
            if seen.insert(k).inserted { out.append(e.rect) }
        }
        return out.sorted { $0.minY < $1.minY }
    }

    /// Ink bounding box (points) of the first chevron: a right-pointing chevron is taller than wide, a down one wider.
    func chevronInk(_ state: PopoverState) throws -> CGSize {
        let chev = try #require(try rects("row-chev", in: state).first)
        let png = try Fidelity.render(PopoverView(state: state), width: 360).png
        let rep = try #require(NSBitmapImageRep(data: png))
        let x0 = Int((chev.minX - 1) * 2), y0 = Int((chev.minY - 1) * 2), x1 = Int((chev.maxX + 1) * 2), y1 = Int((chev.maxY + 1) * 2)
        let bg = try #require(rep.colorAt(x: x0, y: y0))
        var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1
        for y in y0..<y1 { for x in x0..<x1 {
            guard let c = rep.colorAt(x: x, y: y), abs(c.brightnessComponent - bg.brightnessComponent) > 0.2 else { continue }
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        try #require(maxX >= 0, "no chevron ink found in \(chev)")
        return CGSize(width: Double(maxX - minX + 1) / 2, height: Double(maxY - minY + 1) / 2)
    }

    @Test func securityRowShowsTheChevronClosedAndRotatedWhenOpen() throws {
        let closed = try chevronInk(Fixtures.security())
        #expect(closed.height > closed.width + 1, "closed chevron points right (taller than wide): \(closed)")
        let open = try chevronInk(Fixtures.securityOpen())
        #expect(open.width > open.height + 1, "open chevron points down (wider than tall): \(open)")
        // Every security row has one: next and serve (npm) in 16A, macOS in 16S.
        #expect(try rects("row-chev", in: Fixtures.security()).count == 2)
        #expect(try rects("row-chev", in: Fixtures.securityMacos()).count == 2)   // serve + macOS security row
        #expect(try rects("row-chev", in: Fixtures.security(), dark: true).count == 2)
    }

    @Test func securityTextStartsOnePointSixteenInAndTheVersionLineAlignsWithTheName() throws {
        for state in [Fixtures.security(), Fixtures.securityMacos(), Fixtures.securityOpen()] {
            let chev = try rects("row-chev", in: state), names = try rects("row-name", in: state), vers = try rects("row-ver", in: state)
            let c = try #require(chev.first)
            let n = try #require(names.first { abs($0.minY - c.minY) < 12 }), v = try #require(vers.first { $0.minY > n.minY && $0.minY - n.minY < 24 })
            #expect(abs(c.width - 10) < 0.5 && abs(c.height - 10) < 0.5 && abs(c.minX - 14) < 0.5, "10x10 chevron at x 14: \(c)")
            #expect(abs(n.minX - 30) < 0.5 && abs(v.minX - 30) < 0.5, "name \(n.minX) and version line \(v.minX) start at 30 (chevron + 6 pt gap)")
        }
    }

    @Test func statusRowsOfARunHaveNoChevronButKeepTheIndentWhileNonRunSecurityRowsKeepIt() throws {
        let state = Fixtures.securityRunning()      // 16L-1: next (not in the run, disabled Update), serve Updating
        let secRows = try #require(state.groups.first { $0.isSecurity }).rows
        #expect(secRows.map(\.trailing) == [.copyAndUpdateDisabled, .status(.updating, canViewLog: false)])
        let chevs = try rects("row-chev", in: state)
        #expect(chevs.count == 1, "only `next` keeps a chevron, the status row has none: \(chevs)")
        let names = try rects("row-name", in: state)
        #expect(names.count >= 2 && abs(names[0].minX - 30) < 0.5 && abs(names[1].minX - 30) < 0.5, "serve keeps the indent: \(names.prefix(2))")
        let vers = try rects("row-ver", in: state)
        #expect(abs(vers[1].minX - 30) < 0.5)
        // Homebrew rows below are not indented.
        #expect(names.contains { abs($0.minX - 14) < 0.5 })
    }

    @Test func chevronIsHiddenFromVoiceOverAndTheRowReportsExpandedOrCollapsed() {
        let m = model(QAFixtures.security)
        #expect(securityRows(m)[0].security?.accessibilityValue == "collapsed")
        m.actions().toggleDetails(QAFixtures.nextSecurity.id)
        #expect(securityRows(m)[0].security?.accessibilityValue == "expanded")
        #expect(securityRows(m)[1].security?.accessibilityValue == "collapsed")
    }

    static let longSummary = String(repeating: "Path traversal in the static file handler lets a request read files outside the served directory. ", count: 3)
        .prefix(280).trimmingCharacters(in: .whitespaces)

    @Test func longSummaryRendersFullyAndTheWindowShrinksBackExactly() async {
        #expect(Self.longSummary.count >= 270)
        func serve(_ summary: String) -> UpdateItem {
            UpdateItem(source: .npm, name: "serve", currentVersion: "14.2.0", latestVersion: "14.2.4",
                       advisories: [SecurityAdvisory(ids: ["CVE-2025-47932"], severity: .high, summary: summary)!])
        }
        func openHeight(_ summary: String) async -> (before: CGRect, open: CGRect, closed: CGRect) {
            let m = Fixtures.model(results: [SourceResult(target: .npm, items: [serve(summary)])])
            let window = await WindowFitTests.hostedWindow(m)
            defer { window.orderOut(nil) }
            let before = window.frame
            m.actions().toggleDetails(QAFixtures.serveSecurity.id)
            await WindowFitTests.settle(window, until: { window.frame.height > before.height + 20 })
            let open = window.frame
            m.actions().toggleDetails(QAFixtures.serveSecurity.id)
            await WindowFitTests.settle(window, until: { abs(window.frame.height - before.height) < 0.5 })
            return (before, open, window.frame)
        }
        let short = await openHeight("Path traversal in the static file handler")
        let long = await openHeight(Self.longSummary)
        #expect(long.open.height > short.open.height + 20, "280 chars must take more lines than one: \(long.open.height) vs \(short.open.height)")
        for r in [short, long] {
            #expect(abs(r.closed.height - r.before.height) < 0.5, "shrinks back to \(r.before.height), is \(r.closed.height)")
            #expect(abs(r.closed.maxY - r.before.maxY) < 0.5)
        }
        // Not clamped to 2 lines: 280 chars at 12 pt in a ~300 pt column need 4 or more lines.
        #expect(long.open.height - long.before.height > short.open.height - short.before.height + 2 * Metric.lh(12) - 1)
    }

    // MARK: Long names never run under the capsule, tags or the trailing control (16Y-C)


    @Test func longNamesTruncateAndNeverOverlapTagsOrTheTrailingControl() throws {
        let state = Fixtures.securityModel(QAFixtures.longNames).popoverState
        let collector = MeasureCollector()
        let root = PopoverView(state: state).environment(\.solidChrome, true).environment(\.snapshotMode, true)
            .fixedSize(horizontal: false, vertical: true).measureRoot(collector)
        let r = ImageRenderer(content: root); r.scale = 1; r.proposedSize = ProposedViewSize(width: 360, height: nil)
        _ = r.nsImage
        let tagKeys: Set = ["tag-security", "tag-lock", "tag-major", "tag-restart"]
        let ctlKeys: Set = ["row-update", "row-copy", "row-major-update", "row-open-su"]
        let tags = collector.entries.filter { tagKeys.contains($0.key) }, ctls = collector.entries.filter { ctlKeys.contains($0.key) }
        #expect(tags.count >= 7, "fixture must render every tag kind: \(tags.map(\.key))")
        #expect(Set(tags.map(\.key)) == tagKeys)
        var checked = 0
        for t in tags {
            for c in ctls where t.rect.minY < c.rect.maxY && c.rect.minY < t.rect.maxY {
                checked += 1
                #expect(t.rect.maxX <= c.rect.minX + 0.5, "\(t.key) ends at \(t.rect.maxX), runs under \(c.key) starting at \(c.rect.minX)")
            }
        }
        #expect(checked >= 5, "tags and trailing controls must share rows: \(checked)")
        for e in collector.entries where e.key == "row-name" { #expect(e.rect.maxX <= 360.5, "name column leaves the window: \(e.rect)") }
    }

    @Test func hostedWindowWithLongNamesStaysThreeHundredSixtyWide() async {
        let m = Fixtures.securityModel(QAFixtures.longNames)
        let window = await WindowFitTests.hostedWindow(m)
        defer { window.orderOut(nil) }
        #expect(abs(window.frame.width - 360) < 0.5, "width \(window.frame.width)")
        m.actions().toggleDetails(QAFixtures.nextSecurity.id)
        WindowFitTests.settle()
        #expect(abs(window.frame.width - 360) < 0.5)
    }

    @Test func tagsAndCapsulesKeepTheirNaturalWidthWhileOnlyTheNameGivesWay() throws {
        let state = Fixtures.securityModel(QAFixtures.longNames).popoverState
        let rows = state.groups.flatMap(\.rows) + state.groups.flatMap { $0.major?.rows ?? [] }
        func measure(_ width: CGFloat) -> [MeasureEntry] {
            let collector = MeasureCollector()
            let root = VStack(spacing: 0) { ForEach(rows) { RowView(row: $0, actions: PopoverActions()) } }
                .frame(width: width).fixedSize(horizontal: false, vertical: true)
                .environment(\.solidChrome, true).environment(\.snapshotMode, true).measureRoot(collector)
            let r = ImageRenderer(content: root); r.scale = 1; r.proposedSize = ProposedViewSize(width: width, height: nil)
            _ = r.nsImage
            return collector.entries
        }
        let tagKeys: Set = ["tag-security", "tag-lock", "tag-major", "tag-restart"]
        let natural = measure(1200).filter { tagKeys.contains($0.key) }
        let narrow = measure(200).filter { tagKeys.contains($0.key) }
        #expect(natural.count >= 7 && natural.count == narrow.count)
        for (n, t) in zip(natural, narrow) { #expect(abs(n.rect.width - t.rect.width) < 0.5, "\(t.key): \(t.rect.width) vs natural \(n.rect.width)") }
        let names = measure(200).filter { $0.key == "row-name" }, wideNames = measure(1200).filter { $0.key == "row-name" }
        #expect(zip(names, wideNames).contains { $0.0.rect.width < $0.1.rect.width - 20 }, "the name column is what shrinks")
    }
}
