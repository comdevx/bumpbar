import Testing
import Foundation
import BumpbarCore
@testable import BumpbarUI

/// The feedback timer the tests drive by hand: `requested(n)` returns once the model asked for its n-th wait,
/// `release(n)` ends that wait. No real time passes.
final class PauseStub: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var finished = 0
    private var requests: [Int: Gate] = [:]
    private var releases: [Int: Gate] = [:]
    private(set) var durations: [TimeInterval] = []
    private func gate(_ map: inout [Int: Gate], _ i: Int) -> Gate { if let g = map[i] { return g }; let g = Gate(); map[i] = g; return g }
    func pause(_ seconds: TimeInterval) async {
        let (i, req, rel) = lock.withLock { () -> (Int, Gate, Gate) in
            count += 1; durations.append(seconds)
            return (count, gate(&requests, count), gate(&releases, count))
        }
        req.open()
        // The waits of two copies may start in either order: remember which one belongs to a cancelled (superseded) copy.
        await withTaskCancellationHandler { await rel.wait() } onCancel: { [self] in lock.withLock { cancelled.insert(i) } }
        lock.withLock { finished += 1 }
    }
    private var cancelled: Set<Int> = []
    /// Ends the wait of the copy that was superseded (cancelled); false if none was cancelled.
    func releaseCancelled() -> Bool {
        let ids = lock.withLock { cancelled }
        for i in ids { release(i) }
        return !ids.isEmpty
    }
    /// Ends every wait that was not cancelled.
    func releaseLive() { let (n, c) = lock.withLock { (count, cancelled) }; for i in 1...max(n, 1) where !c.contains(i) { release(i) } }
    /// True once the model asked for its n-th wait; gives up (false) instead of hanging when it never does.
    func requested(_ n: Int) async -> Bool {
        let end = Date().addingTimeInterval(10)
        while Date() < end { if lock.withLock({ count >= n }) { return true }; try? await Task.sleep(for: .milliseconds(2)) }
        return lock.withLock { count >= n }
    }
    /// True once the n-th wait has returned to the model.
    func ended(_ n: Int) async -> Bool {
        let end = Date().addingTimeInterval(10)
        while Date() < end { if lock.withLock({ finished >= n }) { return true }; try? await Task.sleep(for: .milliseconds(2)) }
        return lock.withLock { finished >= n }
    }
    func release(_ n: Int) { lock.withLock { gate(&releases, n) }.open() }
}

/// Yields until `condition` holds (bounded, so a failing test fails instead of hanging).
@MainActor private func settles(_ condition: @MainActor () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(10)
    while Date() < end { if condition() { return true }; try? await Task.sleep(for: .milliseconds(2)) }
    return condition()
}

@MainActor
@Suite(.timeLimit(.minutes(2)))
struct CopyFeedbackTests {
    let npm = Fixtures.npmMajor, nest = Fixtures.nestMajor

    func makeModel(_ pause: PauseStub, system: StubSystem = StubSystem(), logs: StubLogReader = StubLogReader()) -> AppModel {
        let m = AppModel(checker: StubChecker(), runner: StubUpdater(), system: system, logReader: logs,
                         defaults: isolatedDefaults(), now: { Fixtures.date(9, 30) }, calendar: Fixtures.calendar,
                         pause: { await pause.pause($0) }, currentMacOSVersion: "26.6.2")
        m.setResults(Fixtures.populatedResults, checkedAt: Fixtures.date(9, 0))
        m.toggleMajor(String(UpdateGroup.npm.rawValue))
        return m
    }

    private func majorRows(_ m: AppModel) -> [RowState] {
        m.popoverState.groups.flatMap { $0.major?.rows ?? [] }
    }

    @Test func copyingARowMarksOnlyThatRowForOneAndAHalfSeconds() async {
        let pause = PauseStub(), system = StubSystem()
        let m = makeModel(pause, system: system)
        #expect(majorRows(m).allSatisfy { !$0.copied })
        m.copyCommand(itemID: npm.id)
        #expect(system.copied == ["npm install -g npm@12.2.3"])
        #expect(majorRows(m).filter(\.copied).map(\.id) == [npm.id])
        #expect(await pause.requested(1))
        #expect(pause.durations == [1.5])
        #expect(majorRows(m).filter(\.copied).map(\.id) == [npm.id])   // still shown until the wait ends
        pause.release(1)
        #expect(await settles { m.copiedItemID == nil })
        #expect(majorRows(m).allSatisfy { !$0.copied })
    }

    @Test func secondCopyRestartsTheTimeAndTheFirstWaitCannotClearIt() async {
        let pause = PauseStub(), system = StubSystem()
        let m = makeModel(pause, system: system)
        m.copyCommand(itemID: npm.id)
        #expect(await pause.requested(1))
        m.copyCommand(itemID: npm.id)
        #expect(await pause.requested(2))
        #expect(system.copied.count == 2)
        pause.release(1)                        // the old wait ends: the restarted feedback stays
        #expect(await pause.ended(1))
        for _ in 0..<200 { await Task.yield() }
        #expect(m.copiedItemID == npm.id)
        pause.release(2)
        #expect(await settles { m.copiedItemID == nil })
    }

    @Test func copyingAnotherRowMovesTheCheck() async {
        let pause = PauseStub()
        let m = makeModel(pause)
        m.copyCommand(itemID: npm.id)
        m.copyCommand(itemID: nest.id)
        #expect(majorRows(m).filter(\.copied).map(\.id) == [nest.id])
        #expect(await pause.requested(2))
        #expect(pause.releaseCancelled())      // the first row's (superseded) wait must not clear the second row
        #expect(await pause.ended(1))
        for _ in 0..<200 { await Task.yield() }
        #expect(m.copiedItemID == nest.id)
        pause.releaseLive()
        #expect(await settles { m.copiedItemID == nil })
    }

    @Test func aRefusedCopyShowsNoFeedback() {
        let pause = PauseStub(), system = StubSystem()
        let m = makeModel(pause, system: system)
        m.copyCommand(itemID: "npm:does-not-exist")
        #expect(system.copied.isEmpty && m.copiedItemID == nil)
    }

    @Test func logButtonsShowCopiedOnlyOnTheClickedOne() async {
        let pause = PauseStub(), system = StubSystem(), logs = StubLogReader()
        let m = makeModel(pause, system: system, logs: logs)
        let path = "/tmp/bumpbar-copy.log"
        logs.set(path, """
            Bumpbar update log
            Source: npm
            Item: npm (11.20.0 -> 12.2.3)
            Command: /opt/homebrew/bin/npm install -g npm@12.2.3
            Started: 2026-11-29T09:26:06Z
            Result: Failed
            Exit code: 1

            --- stdout ---

            --- stderr ---
            boom
            """)
        m.restoreRun(items: [ItemRunState(item: npm, status: .failed(exitCode: 1, message: nil), logPath: path)], running: false)
        m.viewLog(itemID: npm.id)
        #expect(m.viewedLog != nil)
        m.copyLogCommand()
        #expect(m.copiedLogButton == .command)
        #expect(system.copied.last == m.viewedLog?.command)
        #expect(await pause.requested(1))
        pause.release(1)
        #expect(await settles { m.copiedLogButton == nil })
        m.copyLog()
        #expect(m.copiedLogButton == .log)
        #expect(system.copied.last == m.viewedLog?.fullText)
        #expect(await pause.requested(2))
        pause.release(2)
        #expect(await settles { m.copiedLogButton == nil })
    }

    @Test func logCopyButtonsKeepTheirSizeWhileCopied() throws {
        let content = Fixtures.logContent()
        let idle = try Fidelity.render(LogView(content: content), width: 640)
        for state in [LogCopyButton.log, .command] {
            let copied = try Fidelity.render(LogView(content: content, copied: state), width: 640)
            #expect(copied.rects.height == idle.rects.height)
            for key in ["log-copy", "log-copy-cmd", "log-reveal", "log-retry", "log-actions"] {
                let a = try #require(idle.rects.keys[key]), b = try #require(copied.rects.keys[key])
                #expect(a.x == b.x && a.y == b.y && a.w == b.w && a.h == b.h, "\(key) moved or resized while \(state) is copied")
            }
        }
    }
}
