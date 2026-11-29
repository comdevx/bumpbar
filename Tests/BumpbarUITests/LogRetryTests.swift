import Testing
import SwiftUI
import AppKit
import Foundation
import BumpbarCore
@testable import BumpbarUI

private func logText(item: UpdateItem, result: String, exit: Int32? = nil, stdout: String = "", stderr: String = "") -> String {
    """
    Bumpbar update log
    Source: \(item.source.rawValue)
    Item: \(item.displayName) (\(item.currentVersion ?? "?") -> \(item.latestVersion))
    Command: /usr/bin/sudo -A /opt/homebrew/bin/mas update \(item.name)
    Started: 2026-11-29T09:26:06Z
    Result: \(result)
    Exit code: \(exit.map(String.init) ?? "-")

    --- stdout ---
    \(stdout)
    --- stderr ---
    \(stderr)

    """
}

private func waitFor(timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

/// Checker that holds a check open until its gate opens.
private final class GatedChecker: Checking, @unchecked Sendable {
    let gate = Gate()
    func checkAll(_ targets: [CheckTarget], started: @Sendable (CheckTarget) async -> Void) async -> [SourceResult] { await gate.wait(); return [] }
}

/// Retry in the log window (task 13, frame 12): the window follows the new attempt, blocked/done states are explicit.
@MainActor
@Suite(.timeLimit(.minutes(2)))
struct LogRetryTests {
    let telegram = Fixtures.telegram
    let oldPath = "/tmp/bumpbar-retry-old.log"
    let newPath = "/tmp/bumpbar-retry-new.log"

    func makeModel(updater: StubUpdater, logs: StubLogReader, checker: (any Checking)? = nil) -> AppModel {
        let m = AppModel(checker: checker ?? StubChecker(), runner: updater, system: StubSystem(), logReader: logs,
                         defaults: isolatedDefaults(), now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar,
                         logPollInterval: 0.01, currentMacOSVersion: "26.6.2")
        m.setResults([target(.appStore, [telegram])], checkedAt: Fixtures.date(9, 0))
        return m
    }

    /// A model that already ran Telegram once (Warning, timed out) and shows that log.
    func modelViewingWarning(updater: StubUpdater, logs: StubLogReader, checker: (any Checking)? = nil) async -> AppModel {
        let m = makeModel(updater: updater, logs: logs, checker: checker)
        logs.set(oldPath, logText(item: telegram, result: "Warning: Timed out after 1800 s; it may still be running",
                                  stdout: "==> Downloading Telegram (13.2.0)", stderr: "Sorry, try again."))
        updater.script = { _, items in
            RunSummary(items: items.map { ItemRunState(item: $0, status: .warning(message: "Timed out after 1800 s; it may still be running"), logPath: oldPath) }, stopped: false)
        }
        await m.update(itemID: telegram.id)
        m.viewLog(itemID: telegram.id)
        return m
    }

    // (a) the window follows the new attempt
    @Test func retrySwitchesTheWindowToTheNewAttemptAndShowsItsResult() async throws {
        let updater = StubUpdater(), logs = StubLogReader()
        let m = await modelViewingWarning(updater: updater, logs: logs)
        #expect(m.viewedLog?.logPath == oldPath)
        #expect(m.viewedLog?.outcome == .warning)
        #expect(m.logRetry == .available)

        let release = Gate()
        updater.script = { [telegram, newPath, logs] u, items in
            var st = ItemRunState(item: telegram, status: .queued)
            u.emit(.runStarted([st]))
            logs.set(newPath, logText(item: telegram, result: "running", stdout: "==> Downloading Telegram (13.2.0)"))
            st.status = .updating; st.logPath = newPath
            u.emit(.itemChanged(st))
            await release.wait()
            logs.set(newPath, logText(item: telegram, result: "Done", exit: 0, stdout: "==> Downloading Telegram (13.2.0)\n==> Installed"))
            st.status = .done
            return RunSummary(items: [st], stopped: false)
        }
        let retry = Task { await m.retryViewedItem() }

        let switched = await waitFor { m.viewedLog?.logPath == newPath }
        #expect(switched, "the window must show the new attempt's log while it runs")
        #expect(m.viewedLog?.outcome == .running)
        #expect(m.viewedLog?.title == "Telegram: updating")
        #expect(m.viewedLog?.result == "Updating…")
        #expect(m.viewedLog?.started.hasSuffix("· running") == true)
        #expect(m.logRetry == .running)
        // Output that arrives while it runs shows up without any further action (the window polls the file).
        logs.set(newPath, logText(item: telegram, result: "running", stdout: "==> Downloading Telegram (13.2.0)\n==> Verifying"))
        let streamed = await waitFor { m.viewedLog?.lines.last?.text == "==> Verifying" }
        #expect(streamed, "output written to the log file during the run must reach the window")

        release.open()
        await retry.value
        #expect(m.viewedLog?.logPath == newPath)
        #expect(m.viewedLog?.outcome == .done)
        #expect(m.viewedLog?.title == "Telegram: updated")
        #expect(m.viewedLog?.result == "Done")
        #expect(m.viewedLog?.lines.last?.text == "==> Installed")
        #expect(m.logRetry == .hidden(previous: "Warning (timed out)"))
    }

    // The window switches the instant Retry is pressed, before the runner emits anything.
    @Test func retrySwitchesToUpdatingBeforeTheRunnerEmitsAnything() async throws {
        let updater = StubUpdater(), logs = StubLogReader()
        let m = await modelViewingWarning(updater: updater, logs: logs)
        #expect(m.viewedLog?.outcome == .warning)

        let entered = Gate(), release = Gate()
        updater.script = { [telegram, newPath] _, _ in
            entered.open()
            await release.wait()   // holds before any runStarted / itemChanged event
            return RunSummary(items: [ItemRunState(item: telegram, status: .done, logPath: newPath)], stopped: false)
        }
        let retry = Task { await m.retryViewedItem() }
        await entered.wait()

        // Assertions never throw, so the gate below is always opened and a regression fails instead of hanging.
        #expect(m.viewedLog?.outcome == .running)
        #expect(m.viewedLog?.result == "Updating…")
        #expect(m.viewedLog?.title == "Telegram: updating")
        #expect(m.logRetry == .running)

        release.open()
        await retry.value
    }

    @Test func aFailedRetryKeepsRetryAndShowsTheNewFailure() async throws {
        let updater = StubUpdater(), logs = StubLogReader()
        let m = await modelViewingWarning(updater: updater, logs: logs)
        updater.script = { [telegram, newPath, logs] u, _ in
            logs.set(newPath, logText(item: telegram, result: "Failed", exit: 1, stderr: "boom"))
            return RunSummary(items: [ItemRunState(item: telegram, status: .failed(exitCode: 1, message: nil), logPath: newPath)], stopped: false)
        }
        await m.retryViewedItem()
        #expect(m.viewedLog?.logPath == newPath)
        #expect(m.viewedLog?.result == "Failed, exit code 1")
        #expect(m.logRetry == .available)
    }

    @Test func retryThatNeverStartsGoesBackToTheShownAttempt() async throws {
        let updater = StubUpdater(), logs = StubLogReader()
        let m = await modelViewingWarning(updater: updater, logs: logs)
        updater.script = { _, _ in nil }   // the runner refused (busy)
        await m.retryViewedItem()
        #expect(m.viewedLog?.logPath == oldPath)
        #expect(m.viewedLog?.outcome == .warning)
        #expect(m.logRetry == .available)
    }

    // (b) blocked, not silently ignored
    @Test func retryWhileARunIsInProgressIsReportedAsBlockedAndStartsNothing() async throws {
        let updater = StubUpdater(), logs = StubLogReader()
        let m = await modelViewingWarning(updater: updater, logs: logs)
        let ranBefore = updater.ranItems.count
        let release = Gate()
        updater.script = { _, items in await release.wait(); return RunSummary(items: items.map { ItemRunState(item: $0, status: .done) }, stopped: false) }
        let other = Task { await m.update(itemID: telegram.id) }   // a run is now in progress
        #expect(await waitFor { m.isRunning && updater.ranItems.count == ranBefore + 1 })
        #expect(m.logRetry == .blocked)
        await m.retryViewedItem()
        #expect(updater.ranItems.count == ranBefore + 1, "Retry must not start a second run")
        #expect(m.viewedLog?.logPath == oldPath)
        release.open()
        await other.value
    }

    @Test func retryWhileACheckIsInProgressIsReportedAsBlocked() async throws {
        let updater = StubUpdater(), logs = StubLogReader(), checker = GatedChecker()
        let m = await modelViewingWarning(updater: updater, logs: logs, checker: checker)
        let check = Task { await m.checkNow() }
        #expect(await waitFor { m.isChecking })
        #expect(m.logRetry == .blocked)
        let ran = updater.ranItems.count
        await m.retryViewedItem()
        #expect(updater.ranItems.count == ran)
        checker.gate.open()
        await check.value
        #expect(m.logRetry == .available)
    }

    // (c) nothing to retry on a Done log
    @Test func aDoneLogHasNoRetryAndNoPreviousAttemptNote() async throws {
        let updater = StubUpdater(), logs = StubLogReader()
        let m = makeModel(updater: updater, logs: logs)
        logs.set(newPath, logText(item: telegram, result: "Done", exit: 0, stdout: "ok"))
        m.restoreRun(items: [ItemRunState(item: telegram, status: .done, logPath: newPath)], running: false)
        m.viewLog(itemID: telegram.id)
        #expect(m.viewedLog?.outcome == .done)
        #expect(m.logRetry == .hidden(previous: nil))
        await m.retryViewedItem()
        #expect(updater.ranItems.isEmpty, "a Done attempt has nothing to retry")
    }

    @Test func skippedAndFailedLogsKeepRetry() async throws {
        let logs = StubLogReader(), m = makeModel(updater: StubUpdater(), logs: logs)
        for (result, exit) in [("Skipped: Password prompt cancelled", Int32(1)), ("Failed", Int32(3))] {
            logs.set(newPath, logText(item: telegram, result: result, exit: exit))
            m.restoreRun(items: [ItemRunState(item: telegram, status: .failed(exitCode: exit, message: nil), logPath: newPath)], running: false)
            m.viewLog(itemID: telegram.id)
            #expect(m.logRetry == .available, "\(result)")
        }
    }

    @Test func openingAnotherLogForgetsThePreviousAttemptNote() async throws {
        let updater = StubUpdater(), logs = StubLogReader()
        let m = await modelViewingWarning(updater: updater, logs: logs)
        updater.script = { [telegram, newPath, logs] _, _ in
            logs.set(newPath, logText(item: telegram, result: "Done", exit: 0))
            return RunSummary(items: [ItemRunState(item: telegram, status: .done, logPath: newPath)], stopped: false)
        }
        await m.retryViewedItem()
        #expect(m.logRetry == .hidden(previous: "Warning (timed out)"))
        m.viewLog(itemID: telegram.id)
        #expect(m.logRetry == .hidden(previous: nil))
    }
}

struct LogContentRetryTests {
    func parse(_ result: String, exit: Int32? = nil) -> LogContent? {
        LogParser.parse(logText(item: Fixtures_telegram, result: result, exit: exit))
    }
    let Fixtures_telegram = item(.appStore, "747648890", "12.1", "12.2", display: "Telegram", password: true)

    @Test func titlesFollowTheOutcome() {
        #expect(parse("running")?.title == "Telegram: updating")
        #expect(parse("Done", exit: 0)?.title == "Telegram: updated")
        #expect(parse("Warning: Timed out after 1800 s; it may still be running")?.title == "Telegram: update warning")
        #expect(parse("Failed", exit: 3)?.title == "Telegram: update failed")
        #expect(parse("Skipped: Password prompt cancelled")?.title == "Telegram: update skipped")
    }

    @Test func runningLogShowsUpdatingAndNoDuration() {
        let c = parse("running")
        #expect(c?.outcome == .running)
        #expect(c?.result == "Updating…")
        #expect(c?.started.hasSuffix(" · running") == true)
    }

    @Test func shortResultForThePreviousAttemptNote() {
        #expect(parse("Warning: Timed out after 1800 s; it may still be running")?.shortResult == "Warning (timed out)")
        #expect(parse("Warning: Still listed as outdated after the update: /Applications/Telegram.app")?.shortResult == "Warning (still outdated)")
        #expect(parse("Failed", exit: 243)?.shortResult == "Failed (exit 243)")
        #expect(parse("Failed: Timed out after 7 s")?.shortResult == "Failed (timed out)")
        #expect(parse("Failed: Tool not found: brew")?.shortResult == "Failed (tool not found)")
        #expect(parse("Skipped: Password prompt cancelled")?.shortResult == "Skipped")
        #expect(parse("Done", exit: 0)?.shortResult == "Done")
    }
}

/// Frame 8 dark: the password panel follows the system appearance (task 13).
@MainActor
struct PasswordPanelAppearanceTests {
    struct Shot {
        let rep: NSBitmapImageRep
        let rects: LiveRects
        func luminance(x: Double, y: Double) -> Double {
            guard let c = rep.colorAt(x: Int(x * 2), y: Int(y * 2))?.usingColorSpace(.sRGB) else { return -1 }
            return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        }
        /// Brightest and darkest pixel inside the measured element.
        func extremes(_ key: String) -> (min: Double, max: Double) {
            let r = rects.keys[key]!
            var lo = 2.0, hi = -1.0
            for yy in stride(from: r.y + 1, to: r.y + r.h - 1, by: 0.5) {
                for xx in stride(from: r.x + 1, to: r.x + r.w - 1, by: 0.5) {
                    let l = luminance(x: xx, y: yy); lo = min(lo, l); hi = max(hi, l)
                }
            }
            return (lo, hi)
        }
    }

    func shot(dark: Bool) throws -> Shot {
        let (png, rects) = try Fidelity.render(PasswordPromptView(model: Fixtures.passwordDark()), width: 300, dark: dark)
        return Shot(rep: try #require(NSBitmapImageRep(data: png)), rects: rects)
    }

    @Test func darkPanelUsesLightTextOnADarkPanel() throws {
        let s = try shot(dark: true)
        #expect(s.luminance(x: 6, y: 100) < 0.25, "panel background must be dark")
        #expect(s.extremes("pw-title").max > 0.8, "title text must be light")
        #expect(s.extremes("pw-text").max > 0.65, "detail text must be light")
        let field = try #require(s.rects.keys["pw-field"])
        #expect(s.luminance(x: field.x + 3, y: field.y + field.h / 2) < 0.2, "password field must be dark")
        #expect(s.extremes("pw-field").max > 0.8, "typed dots must be light")
        let cancel = try #require(s.rects.keys["pw-cancel"])
        #expect(s.luminance(x: cancel.x + 4, y: cancel.y + cancel.h / 2) < 0.4, "Cancel must not be a white pill")
    }

    @Test func lightPanelKeepsDarkTextOnALightPanel() throws {
        let s = try shot(dark: false)
        #expect(s.luminance(x: 6, y: 100) > 0.85)
        #expect(s.extremes("pw-title").min < 0.2)
        let field = try #require(s.rects.keys["pw-field"])
        #expect(s.luminance(x: field.x + 3, y: field.y + field.h / 2) > 0.95)
    }

    @Test func darkTokensMatchTheMockup() {
        let t = Theme(scheme: .dark), l = Theme(scheme: .light)
        #expect(t.pwTitle != l.pwTitle && t.pwFieldBg != l.pwFieldBg && t.pwCancelBg != l.pwCancelBg && t.pwWrong != l.pwWrong)
    }
}
