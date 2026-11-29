import Foundation
import BumpbarCore

/// Owner/QA hook: `Bumpbar --qa-open <target>` opens one window or popover state with fixture content right after
/// launch, so window frames can be measured in the real app. Active ONLY on an exact match of the argument and a
/// known target; it never runs checks or updates, never persists results and never touches sudo.
public enum QAOpen {
    public static let argument = "--qa-open"

    public enum Target: Equatable, Sendable {
        case settings
        /// Settings with the login-item hint row appearing after 3 s.
        case settingsHint
        case log
        case logLong
        /// Log window whose log is swapped for one with a short command after 5 s and back after 10 s.
        case logSwitch
        /// Log window stepping through frame 12 every `logStepSeconds`: before, running, done, blocked.
        case logRetry
        /// The password panel with a stub model.
        case passwordPreview
        /// The password panel; "Wrong password" line switched on after 1 s and off again after 6 s.
        case passwordWrong
        /// Popover state `first`; `then` replaces it after `popoverStepSeconds`.
        case popover(first: PopoverScenario, then: PopoverScenario?)
    }

    public enum PopoverScenario: String, Equatable, Sendable, CaseIterable {
        case list, long, many, updating, finished, empty, filter, more, selfupdate
        /// Frame 13: majors collapsed / expanded; frame 14: a fast and a slow source while checking.
        case major, majorOpen = "major-open", checking, checkingSlow = "checking-slow"
    }

    public static let popoverStepSeconds = 12.0
    public static let logStepSeconds = 6.0

    /// The target requested by `arguments`, or nil. The value must follow the flag directly and match exactly.
    public static func parse(_ arguments: [String]) -> Target? {
        guard let i = arguments.firstIndex(of: argument), arguments.indices.contains(i + 1) else { return nil }
        let value = arguments[i + 1]
        switch value {
        case "settings": return .settings
        case "settings-hint": return .settingsHint
        case "log": return .log
        case "log-long": return .logLong
        case "log-switch": return .logSwitch
        case "log-retry": return .logRetry
        case "password-preview": return .passwordPreview
        case "password-wrong": return .passwordWrong
        default: break
        }
        let prefix = "popover-state="
        guard value.hasPrefix(prefix) else { return nil }
        let names = value.dropFirst(prefix.count).split(separator: ">", omittingEmptySubsequences: false).map(String.init)
        guard names.count <= 2, let first = PopoverScenario(rawValue: names[0]) else { return nil }
        if names.count == 2 {
            guard let then = PopoverScenario(rawValue: names[1]) else { return nil }
            return .popover(first: first, then: then)
        }
        return .popover(first: first, then: nil)
    }

    public static func isRequested(_ arguments: [String]) -> Bool { parse(arguments) != nil }
}

// MARK: - Fixtures

enum QAFixtures {
    static func item(_ source: UpdateSource, _ name: String, _ from: String?, _ to: String, display: String? = nil,
                     password: Bool = false, notify: NotifyReason? = nil, restart: Bool = false) -> UpdateItem {
        UpdateItem(source: source, name: name, displayName: display, currentVersion: from, latestVersion: to,
                   needsPassword: password, notifyOnly: notify, restartRequired: restart)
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

    static var populated: [SourceResult] {
        [SourceResult(target: .homebrew, items: [flutter, zerotier]), SourceResult(target: .appStore, items: [telegram, magnet]),
         SourceResult(target: .npm, items: [playwrightMcp, firebase, playwright, npmMajor, nestMajor]),
         SourceResult(target: .pnpm, items: [pnpmMajor]), SourceResult(target: .rustup, items: [rustStable, rustup]),
         SourceResult(target: .macOS, items: [macTahoe, mac27])]
    }

    /// 39 updates: far taller than the popover cap.
    static var long: [SourceResult] {
        let brew = (1...30).map { item(.homebrewFormula, "formula\($0)", "1.0.\($0)", "1.1.\($0)") }
        return [SourceResult(target: .homebrew, items: brew), SourceResult(target: .appStore, items: [telegram, magnet]),
                SourceResult(target: .npm, items: [playwrightMcp, firebase, playwright, npmMajor, nestMajor]),
                SourceResult(target: .macOS, items: [macTahoe, mac27])]
    }

    /// Many items per group, so "Show N more" and the major-updates row exist.
    static var many: [SourceResult] {
        let hb = (1...8).map { item(.homebrewFormula, "formula\($0)", "1.0.\($0)", "1.1.\($0)") }
        let safe: [UpdateItem] = [
            item(.npm, "@github/copilot", "1.0.70", "1.0.116"), item(.npm, "@google/gemini-cli", "0.34.0", "0.71.1"),
            playwrightMcp, firebase, playwright,
            item(.npm, "depcheck", "1.4.0", "1.4.7"), item(.npm, "nodemon", "3.0.1", "3.1.10"),
            item(.npm, "serve", "14.0.0", "14.2.5"), item(.npm, "yarn", "1.22.0", "1.22.22"),
            item(.npm, "pm2", "5.3.0", "5.4.3"), item(.npm, "typescript", "5.3.0", "5.9.2"), item(.npm, "vercel", "32.0.0", "39.0.0")]
        let majors = [npmMajor, nestMajor] + (1...8).map { item(.npm, "major-tool\($0)", "1.0.0", "2.0.0", notify: .major) }
        return [SourceResult(target: .homebrew, items: hb), SourceResult(target: .appStore, items: [telegram, magnet]),
                SourceResult(target: .npm, items: safe + majors), SourceResult(target: .pnpm, items: [pnpmMajor]),
                SourceResult(target: .rustup, items: [rustStable, rustup]), SourceResult(target: .macOS, items: [macTahoe, mac27])]
    }

    /// Frame 13/14: this Mac's data, 12 updates (9 npm majors, 3 macOS).
    static var majorsOnly: [SourceResult] {
        let npm = [("@musistudio/claude-code-router", "1.0.15", "3.1.6"), ("@nestjs/cli", "9.1.8", "12.0.15"), ("next", "13.1.2", "16.4.6"),
                   ("npm", "11.20.0", "12.2.3"), ("npm-check-updates", "16.10.12", "23.1.1"), ("puppeteer-core", "24.37.1", "25.19.0"),
                   ("typescript", "4.9.4", "7.0.2"), ("typescript-language-server", "5.3.0", "6.1.0"), ("uipro-cli", "1.3.0", "2.2.3")]
        let safari = item(.macOS, "Safari", nil, "27.2", notify: .macOS)
        return [SourceResult(target: .npm, items: npm.map { item(.npm, $0.0, $0.1, $0.2, notify: .major) }),
                SourceResult(target: .macOS, items: [safari, macTahoe, mac27])]
    }

    static var runItems: [ItemRunState] {
        [ItemRunState(item: flutter, status: .done), ItemRunState(item: playwrightMcp, status: .updating),
         ItemRunState(item: firebase, status: .queued),
         ItemRunState(item: playwright, status: .failed(exitCode: 243, message: nil), logPath: "/tmp/bumpbar-qa.log"),
         ItemRunState(item: rustStable, status: .queued), ItemRunState(item: rustup, status: .queued),
         ItemRunState(item: zerotier, status: .queued), ItemRunState(item: telegram, status: .queued),
         ItemRunState(item: magnet, status: .skipped(reason: "Password prompt cancelled"))]
    }

    static let runTails = [playwright.id: "npm error code EACCES\nnpm error syscall rename\nnpm error path /opt/homebrew/lib/node_modules/playwright"]

    static let longCommand = "npm install -g playwright@1.65.1 @playwright/mcp@0.0.86 firebase-tools@15.37.0 @nestjs/cli@12.0.15 typescript@5.9.2 vercel@39.0.0 pm2@5.4.3 serve@14.2.5 nodemon@3.1.10 depcheck@1.4.7 yarn@1.22.22 @github/copilot@1.0.116 @google/gemini-cli@0.71.1"

    static func logContent(extraLines: Int = 0, command: String = "npm install -g playwright@1.65.1") -> LogContent {
        var lines: [(String, LogLine.Kind)] = [
            ("$ npm install -g playwright@1.65.1", .command),
            ("npm warn deprecated inflight@1.0.6: This module is not supported", .plain),
            ("npm http fetch GET 200 https://registry.npmjs.org/playwright 182ms", .plain),
            ("npm timing reify:loadTrees Completed in 2214ms", .plain),
        ]
        lines += (0..<extraLines).map { ("npm http fetch GET 200 https://registry.npmjs.org/package-\($0) \($0 % 90)ms", .plain) }
        lines += [
            ("npm error code EACCES", .error), ("npm error syscall rename", .error),
            ("npm error path /opt/homebrew/lib/node_modules/playwright", .error), ("npm error errno -13", .error),
            ("npm error A complete log of this run can be found in: ~/.npm/_logs/debug-0.log", .plain),
        ]
        return LogContent(
            title: "playwright: update failed", source: "npm global", command: command,
            started: "2026-11-26 09:05:12 · 14.2 s", result: "Failed, exit code 243", isFailure: true,
            lines: lines.enumerated().map { LogLine(id: $0.offset, text: $0.element.0, kind: $0.element.1) })
    }

    /// Frame 12: a Telegram App Store update that timed out (Warning), its running retry, and the finished retry.
    static func retryLogs() -> (before: LogContent, running: LogContent, done: LogContent) {
        let command = "/usr/bin/sudo -A /opt/homebrew/bin/mas update 747648890"
        func lines(_ texts: [(String, LogLine.Kind)]) -> [LogLine] { texts.enumerated().map { LogLine(id: $0.offset, text: $0.element.0, kind: $0.element.1) } }
        let head: [(String, LogLine.Kind)] = [("$ \(command)", .command), ("==> Downloading Telegram (13.2.0)", .plain)]
        var before = LogContent(title: "Telegram: update warning", source: "App Store", command: command, started: "2026-11-29 09:26:06 · 30 min",
                                result: "Warning: Timed out after 1800 s; it may still be running", isFailure: false,
                                lines: lines(head + [("Sorry, try again.", .error)]), itemID: telegram.id, logPath: "/tmp/bumpbar-qa-retry-before.log", outcome: .warning)
        before.itemID = telegram.id
        var running = before.startingRetry(at: Date())
        running.lines = lines(head); running.logPath = "/tmp/bumpbar-qa-retry-after.log"
        var done = running
        done.title = "Telegram: updated"; done.result = "Done"; done.outcome = .done
        done.started = running.started.replacingOccurrences(of: "running", with: "41 s")
        done.lines = lines([("$ \(command)", .command)])
        return (before, running, done)
    }

    @MainActor static func passwordModel() -> PasswordPromptModel {
        PasswordPromptModel(itemName: "ZeroTier One", userName: "qa-preview",
                            detail: "Homebrew runs the ZeroTier installer with administrator rights (sudo). Bumpbar passes the password to sudo and does not store it.")
    }
}

/// Login item stand-in of QA launches: never touches `SMAppService`.
@MainActor
final class QALoginItem: LoginItemControlling {
    var status: LoginItemStatus = .notRegistered
    func register() throws { throw NSError(domain: "qa", code: 1, userInfo: [NSLocalizedDescriptionKey: "QA stand-in"]) }
    func unregister() throws {}
    func openLoginItemsSettings() {}
}

// MARK: - Applying scenarios to the model

extension AppModel {
    /// QA only: shows a popover scenario with fixture data (no checks, no persistence).
    func qaApply(_ scenario: QAOpen.PopoverScenario) {
        qaResetRun()
        filterText = ""
        let at = Date()
        switch scenario {
        case .list: setResults(QAFixtures.populated, checkedAt: at)
        case .long: setResults(QAFixtures.long, checkedAt: at)
        case .many:
            setResults(QAFixtures.many, checkedAt: at)
            for g in [UpdateGroup.homebrew, .appStore, .pnpm, .rustUv, .macOS] where collapsedGroups.contains(g) == false { toggleGroup(String(g.rawValue)) }
        case .updating:
            setResults(QAFixtures.populated, checkedAt: at)
            restoreRun(items: QAFixtures.runItems, running: true, logTails: QAFixtures.runTails)
        case .finished:
            setResults(QAFixtures.populated, checkedAt: at)
            restoreRun(items: QAFixtures.runItems.map { st in
                var s = st; if s.status == .updating || s.status == .queued { s.status = .done }; return s
            }, running: false, logTails: QAFixtures.runTails)
            qaSetRunNote("7 updated · 1 failed · 1 skipped")
        case .empty: setResults([], checkedAt: at)
        case .selfupdate:
            setResults([], checkedAt: at)
            qaShowRelease(LatestRelease(version: "0.2.0", pageURL: URL(string: "https://github.com/comdevx/bumpbar/releases/tag/v0.2.0")!),
                          running: "0.1.0")
        case .filter:
            setResults(QAFixtures.long, checkedAt: at)
            filterText = "formula1"
        case .major, .majorOpen, .checking, .checkingSlow:
            setResults(QAFixtures.majorsOnly, checkedAt: at)
            if scenario == .majorOpen { toggleMajor(String(UpdateGroup.npm.rawValue)) }
            if scenario == .checking { qaShowCheck(source: .npm, index: 3, total: 7, elapsed: 2) }
            if scenario == .checkingSlow { qaShowCheck(source: .macOS, index: 7, total: 7, elapsed: 24) }
        case .more:
            setResults(QAFixtures.many, checkedAt: at)
            for g in UpdateGroup.allCases { showMore(String(g.rawValue)); if collapsedGroups.contains(g) { toggleGroup(String(g.rawValue)) } }
            toggleMajor(String(UpdateGroup.npm.rawValue))
        }
    }

    func qaResetRun() { restoreRun(items: [], running: false); qaSetRunNote(nil); dismissRun(); qaResetViews(); qaStopCheck() }
}
