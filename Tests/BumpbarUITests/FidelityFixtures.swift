import Foundation
import BumpbarCore
@testable import BumpbarUI

/// Fixture state identical to the content of the approved mockup frames (names, versions, counts, texts).
@MainActor
enum Fixtures {
    nonisolated static let calendar = Calendar.current
    nonisolated static func date(_ h: Int, _ m: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: h, minute: m))!
    }

    static func model(results: [SourceResult], defaults: UserDefaults = isolatedDefaults(), checked: Bool = true,
                      version: String = "0.2.0", checkedAt: Date? = nil) -> AppModel {
        let m = AppModel(checker: StubChecker(), runner: StubUpdater(), system: StubSystem(), logReader: StubLogReader(),
                         defaults: defaults, now: { date(9, 30) }, calendar: calendar, currentMacOSVersion: "26.6.2")
        m.setResults(results, checkedAt: checkedAt ?? (checked ? date(9, 0) : nil))
        // Mockup frames show "Bumpbar 0.2.0 · latest version": running 0.2.0, a lookup found release 0.2.0.
        m.qaShowRelease(LatestRelease(version: version, pageURL: URL(string: "https://github.com/comdevx/bumpbar/releases/tag/v\(version)")!), running: version)
        return m
    }

    static let flutter = item(.homebrewFormula, "flutter", "3.29.3", "3.50.1")
    static let zerotier = item(.homebrewCask, "zerotier-one", "1.16.1", "1.16.2", display: "ZeroTier One", password: true)
    static let telegram = item(.appStore, "747648890", "12.1", "12.2", display: "Telegram", password: true)
    static let magnet = item(.appStore, "441258766", "2.16.0", "2.17.0", display: "Magnet", password: true)
    static let playwrightMcp = item(.npm, "@playwright/mcp", "0.0.64", "0.0.86")
    static let firebase = item(.npm, "firebase-tools", "15.13.0", "15.37.0")
    static let playwright = item(.npm, "playwright", "1.58.2", "1.65.1")
    static let npmMajor = item(.npm, "npm", "11.20.0", "12.2.3", notify: .major)
    static let nestMajor = item(.npm, "@nestjs/cli", "9.1.8", "12.0.15", notify: .major)
    static let pnpmMajor = item(.pnpm, "pnpm", "9.11.0", "12.23.0", notify: .major)
    static let rustStable = item(.rustup, "stable-aarch64-apple-darwin", "1.94.0", "1.100.0", display: "Rust stable toolchain")
    static let rustup = item(.rustup, "rustup", "1.29.0", "1.29.3")
    static let macTahoe = item(.macOS, "Tahoe", "26.6.2", "26.7.3", display: "macOS Tahoe 26.7.3", notify: .macOS, restart: true)
    static let mac27 = item(.macOS, "macOS27", "26.6.2", "27.2.1", display: "macOS 27.2.1", notify: .macOS)

    static var populatedResults: [SourceResult] {
        [target(.homebrew, [flutter, zerotier]), target(.appStore, [telegram, magnet]),
         target(.npm, [playwrightMcp, firebase, playwright, npmMajor, nestMajor]), target(.pnpm, [pnpmMajor]),
         target(.rustup, [rustStable, rustup]), target(.macOS, [macTahoe, mac27])]
    }

    /// The mockup's macOS rows carry details that core does not provide yet (`+ Safari 27.2`, `10.7 GB`).
    static func patchMacExtras(_ s: inout PopoverState) {
        for gi in s.groups.indices where s.groups[gi].title == "macOS" {
            for ri in s.groups[gi].rows.indices {
                s.groups[gi].rows[ri].extra = s.groups[gi].rows[ri].id.hasSuffix("Tahoe") ? "+ Safari 27.2" : "10.7 GB"
            }
        }
    }

    static func populated() -> PopoverState {
        var s = model(results: populatedResults).popoverState
        patchMacExtras(&s)
        return s
    }

    /// Frame 2: shortened to Homebrew (flutter) and macOS; header and footer keep the full-list numbers.
    static func dark() -> PopoverState {
        var s = model(results: [target(.homebrew, [flutter]), target(.macOS, [macTahoe, mac27])]).popoverState
        patchMacExtras(&s)
        s.title = "14 updates available"
        s.footer = .updateAll(count: 9, note: "3 ask for password · 5 skipped")
        return s
    }

    static func updating() -> PopoverState {
        let m = model(results: populatedResults)
        func st(_ i: UpdateItem, _ s: ItemStatus, log: Bool = false) -> ItemRunState {
            ItemRunState(item: i, status: s, logPath: log ? "/tmp/bumpbar-fixture.log" : nil)
        }
        let items = [st(flutter, .done), st(playwrightMcp, .updating), st(firebase, .queued),
                     st(playwright, .failed(exitCode: 243, message: nil), log: true),
                     st(rustStable, .queued), st(rustup, .queued),
                     st(zerotier, .queued), st(telegram, .queued), st(magnet, .skipped(reason: "Password prompt cancelled"))]
        m.restoreRun(items: items, running: true, logTails: [
            playwright.id: "npm error code EACCES\nnpm error syscall rename\nnpm error path /opt/homebrew/lib/node_modules/playwright"])
        return m.popoverState
    }

    static func empty() -> PopoverState { model(results: []).popoverState }

    /// Frame 10: empty state with the new-version banner (0.2.0 available, 0.1.0 running).
    static func selfUpdate() -> PopoverState {
        var s = empty()
        s.versionLine = .none
        s.update = UpdateBanner(latest: "0.2.0", current: "0.1.0")
        return s
    }

    static func many() -> PopoverState {
        let hb = (1...8).map { item(.homebrewFormula, "formula\($0)", "1.0.\($0)", "1.1.\($0)") }
        let npmSafe: [UpdateItem] = [
            item(.npm, "@github/copilot", "1.0.70", "1.0.116"), item(.npm, "@google/gemini-cli", "0.34.0", "0.71.1"),
            playwrightMcp, firebase, playwright,
            item(.npm, "depcheck", "1.4.0", "1.4.7"), item(.npm, "nodemon", "3.0.1", "3.1.10"),
            item(.npm, "serve", "14.0.0", "14.2.5"), item(.npm, "yarn", "1.22.0", "1.22.22"),
            item(.npm, "pm2", "5.3.0", "5.4.3"), item(.npm, "typescript", "5.3.0", "5.9.2"), item(.npm, "vercel", "32.0.0", "39.0.0")]
        let npmMajors = [npmMajor, nestMajor] + (1...8).map { item(.npm, "major-tool\($0)", "1.0.0", "2.0.0", notify: .major) }
        let results = [target(.homebrew, hb), target(.appStore, [telegram, magnet]), target(.npm, npmSafe + npmMajors),
                       target(.pnpm, [pnpmMajor]), target(.rustup, [rustStable, rustup]), target(.macOS, [macTahoe, mac27])]
        let m = model(results: results)
        for g in [UpdateGroup.homebrew, .appStore, .pnpm, .rustUv, .macOS] { m.toggleGroup(String(g.rawValue)) }
        return m.popoverState
    }

    /// Frames 13 and 14: 12 updates (9 npm majors, 3 macOS), running 0.2.1.
    static func majorsModel() -> AppModel {
        var results = QAFixtures.majorsOnly
        let mac = results.removeLast()
        results.append(target(.macOS, mac.items.map { $0.id.hasSuffix("macOS27") ? item(.macOS, "macOS27", "26.6.2", "27.2.1", display: "macOS 27.2.1", notify: .macOS, restart: true) : $0 }))
        return model(results: results, version: "0.2.1", checkedAt: date(9, 1))
    }
    static func majorCollapsed() -> PopoverState { majorsModel().popoverState }
    static func majorExpanded() -> PopoverState {
        let m = majorsModel()
        m.toggleMajor(String(UpdateGroup.npm.rawValue))
        return m.popoverState
    }
    /// Frame 15A: the npm major group with three rows, the copy icon of "npm" showing the green check.
    static func copiedGroup() -> GroupState {
        let m = majorsModel()
        m.toggleMajor(String(UpdateGroup.npm.rawValue))
        m.copyCommand(itemID: npmMajorID)
        var g = m.popoverState.groups.first { $0.id == String(UpdateGroup.npm.rawValue) }!
        var major = g.major!
        major.rows = major.rows.filter { ["next", "npm", "npm-check-updates"].contains($0.name) }
        g.major = major
        return g
    }
    private static var npmMajorID: String { npmMajor.id }
    /// Frame 14A (npm, 3 of 7) and 14B (macOS updates, 7 of 7 after 24 s).
    static func checking(slow: Bool) -> PopoverState {
        let m = majorsModel()
        if slow { m.qaShowCheck(source: .macOS, index: 7, total: 7, elapsed: 24) } else { m.qaShowCheck(source: .npm, index: 3, total: 7, elapsed: 2) }
        return m.popoverState
    }

    // MARK: Frame 16: security fixes (mockup "Bumpbar 0.3.0 · latest version")

    static func securityModel(_ results: [SourceResult]) -> AppModel { model(results: results, version: "0.3.0") }
    /// 16A / 16B: 11 updates, two security rows.
    static func security() -> PopoverState { securityModel(QAFixtures.security).popoverState }
    /// 16I / 16J: the same list with the details of the critical row open.
    static func securityOpen() -> PopoverState {
        let m = securityModel(QAFixtures.security)
        m.toggleSecurityDetails(QAFixtures.nextSecurity.id)
        return m.popoverState
    }
    /// 16S: a point release and a security-only release.
    static func securityMacos() -> PopoverState { securityModel(QAFixtures.securityMacos).popoverState }
    /// 16T: five updates, the macOS security row open.
    static func securityMacosOpen() -> PopoverState {
        let results = [target(.homebrew, [flutter]), target(.npm, [QAFixtures.serveSecurity, firebase, playwright]), target(.macOS, [QAFixtures.macSecurity])]
        let m = securityModel(results)
        m.toggleSecurityDetails(QAFixtures.macSecurity.id)
        return m.popoverState
    }
    /// 16O: six security rows (2 critical, 3 high, macOS) among 15 updates.
    static func securitySix() -> PopoverState {
        func adv(_ id: String, _ s: AdvisorySeverity) -> [SecurityAdvisory] { [QAFixtures.advisory(id, s, "Fixture advisory")] }
        let pm2 = UpdateItem(source: .npm, name: "pm2", currentVersion: "5.4.0", latestVersion: "6.0.5", notifyOnly: .major, advisories: adv("CVE-2025-30001", .critical))
        let http = UpdateItem(source: .npm, name: "http-server", currentVersion: "14.1.0", latestVersion: "14.1.2", advisories: adv("CVE-2025-30002", .high))
        let tsx = UpdateItem(source: .npm, name: "tsx", currentVersion: "4.19.0", latestVersion: "4.19.4", advisories: adv("CVE-2025-30003", .high))
        let results = [target(.homebrew, [flutter, zerotier]),
                       target(.npm, [QAFixtures.nextSecurity, pm2, http, QAFixtures.serveSecurity, tsx, playwrightMcp, firebase, playwright, npmMajor]),
                       target(.rustup, [rustStable, rustup]), target(.macOS, [QAFixtures.macSecurity, macTahoe])]
        return securityModel(results).popoverState
    }

    /// 16G / 16Q: 37 updates, banner, filter, collapsed groups, three security rows.
    static func securityPileup() -> PopoverState {
        let m = securityModel(QAFixtures.securityMany)
        m.qaShowRelease(LatestRelease(version: "0.4.0", pageURL: URL(string: "https://github.com/comdevx/bumpbar/releases/tag/v0.4.0")!), running: "0.3.0")
        for g in [UpdateGroup.homebrew, .appStore, .pnpm, .rustUv, .macOS] { m.toggleGroup(String(g.rawValue)) }
        return m.popoverState
    }

    /// 16L-1 (run, light): "Updating 1 of 8", serve updating, `next` not in the run (disabled Update). The mockup's
    /// Homebrew group lists ZeroTier One inline; the app puts it in "Needs password", so the group is rebuilt to match.
    static func securityRunning() -> PopoverState {
        let m = securityModel(QAFixtures.security)
        m.restoreRun(items: QAFixtures.securityRun(failed: false), running: true)
        var s = m.popoverState
        let sec = s.groups.first { $0.isSecurity }!
        let flutter = s.groups.first { $0.title == "Homebrew" }!.rows[0]
        var zt = s.groups.first { $0.id == "password" }!.rows[0]
        zt.sourcePrefix = nil
        s.groups = [sec, GroupState(id: "0", title: "Homebrew", count: 2, rows: [flutter, zt])]
        return s
    }

    static func settingsModel() -> AppModel {
        let d = isolatedDefaults()
        d.set(true, forKey: "openAtLogin")
        return model(results: [], defaults: d)
    }

    static func logContent() -> LogContent {
        let lines: [(String, LogLine.Kind)] = [
            ("$ npm install -g playwright@1.65.1", .command),
            ("npm warn deprecated inflight@1.0.6: This module is not supported", .plain),
            ("npm http fetch GET 200 https://registry.npmjs.org/playwright 182ms", .plain),
            ("npm http fetch GET 200 https://registry.npmjs.org/playwright-core 95ms", .plain),
            ("npm timing reify:loadTrees Completed in 2214ms", .plain),
            ("npm error code EACCES", .error),
            ("npm error syscall rename", .error),
            ("npm error path /opt/homebrew/lib/node_modules/playwright", .error),
            ("npm error dest /opt/homebrew/lib/node_modules/.playwright-Xk2bQd1a", .error),
            ("npm error errno -13", .error),
            ("npm error Error: EACCES: permission denied, rename '/opt/homebrew/lib/node_modules/playwright'", .error),
            ("npm error   The operation was rejected by your operating system.", .error),
            ("npm error   It is likely you do not have the permissions to access this file as the current user", .error),
            ("npm error A complete log of this run can be found in: ~/.npm/_logs/2026-11-26T02_05_12_481Z-debug-0.log", .plain),
        ]
        return LogContent(
            title: "playwright: update failed", source: "npm global", command: "npm install -g playwright@1.65.1",
            started: "2026-11-26 09:05:12 · 14.2 s", result: "Failed, exit code 243", isFailure: true,
            lines: lines.enumerated().map { LogLine(id: $0.offset, text: $0.element.0, kind: $0.element.1) })
    }

    /// Frame 8, dark variants: the Telegram panel, optionally after a wrong password.
    static func passwordDark(wrong: Bool = false) -> PasswordPromptModel {
        PasswordPromptModel(itemName: "Telegram", wrongPassword: wrong, userName: "jane")
    }

    static func password() -> PasswordPromptModel {
        PasswordPromptModel(
            itemName: "ZeroTier One", userName: "jane",
            detail: "Homebrew runs the ZeroTier installer with administrator rights (sudo). Bumpbar passes the password to sudo and does not store it.")
    }
}
