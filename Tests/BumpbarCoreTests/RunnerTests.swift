import Foundation
import Testing
@testable import BumpbarCore

private let fakePW = "FAKE-runner-password-9"

private struct Rig {
    let logDir = TestPaths.tempDir("logs")
    let stateDir = TestPaths.tempDir("state")
    var logStore: LogStore { LogStore(directory: logDir) }
    var stateStore: RunStateStore { RunStateStore(directory: stateDir) }
    func runner(_ r: CommandRunner, broker: PasswordBroker? = nil, updateTimeout: TimeInterval = 30,
                builder: (@Sendable (UpdateItem) throws -> UpdateCommand)? = nil) -> UpdateRunner {
        if let builder {
            return UpdateRunner(runner: r, broker: broker, logStore: logStore, stateStore: stateStore, updateTimeout: updateTimeout, commandBuilder: builder)
        }
        return UpdateRunner(runner: r, broker: broker, logStore: logStore, stateStore: stateStore, updateTimeout: updateTimeout)
    }
    func logs() -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: logDir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "log" } }
    func allLogText() -> String { logs().map { (try? String(contentsOf: $0, encoding: .utf8)) ?? "" }.joined(separator: "\n") }
}

private func status(_ s: RunSummary?, _ id: String) -> ItemStatus? { s?.items.first { $0.id == id }?.status }

@Suite("Runner: serial queue and statuses")
struct RunnerQueueTests {
    @Test func safeItemsFirstPasswordItemsLastAndAllDone() async {
        let rig = Rig()
        let stub = StubRunner { _ in ok("") }
        let broker = PasswordBroker(prompter: ScriptedPrompter([fakePW]), askpassPath: TestPaths.askpass, baseDirectory: TestPaths.tempDir("b").path)
        let items = [makeItem(.homebrewCask, "pkgcask", password: true), makeItem(.npm, "tool"), makeItem(.homebrewFormula, "wget")]
        let summary = await rig.runner(stub, broker: broker).run(items: items)
        #expect(stub.calls.map(\.line) == ["brew upgrade wget", "npm install -g tool@1.1.0", "brew upgrade --cask pkgcask"])
        #expect(summary?.items.map(\.status) == [.done, .done, .done])
    }

    @Test func exitCodeAndTimeoutMarkOnlyThatItem() async {
        let rig = Rig()
        let stub = StubRunner { call in
            if call.line.contains("bad") { return CommandResult(exitCode: 3, stderr: "boom") }
            if call.line.contains("hang") { return CommandResult(exitCode: 143, timedOut: true) }
            if call.line.contains("gone") { return CommandResult(exitCode: 127, notFound: true) }
            return ok("fine")
        }
        let items = [makeItem(.homebrewFormula, "bad"), makeItem(.homebrewFormula, "hang"), makeItem(.homebrewFormula, "gone"), makeItem(.homebrewFormula, "good")]
        let s = await rig.runner(stub, updateTimeout: 7).run(items: items)
        #expect(status(s, "homebrewFormula:bad") == .failed(exitCode: 3, message: nil))
        #expect(status(s, "homebrewFormula:hang") == .failed(exitCode: nil, message: "Timed out after 7 s"))
        #expect(status(s, "homebrewFormula:gone") == .failed(exitCode: nil, message: "Tool not found: brew"))
        #expect(status(s, "homebrewFormula:good") == .done)
        #expect(stub.calls.count == 4, "a failure never stops the run")
    }

    // abuse row: tool hangs (real process, real timeout)
    @Test func hungRealToolTimesOutAndTheNextItemStillRuns() async {
        let rig = Rig()
        let r = rig.runner(ProcessRunner(killGrace: 1), updateTimeout: 1, builder: { item in
            item.name == "hang" ? UpdateCommand(executable: "/bin/sh", arguments: ["-c", "(sleep 30) & sleep 30"])
                                : UpdateCommand(executable: "/bin/echo", arguments: ["fine"])
        })
        let start = Date()
        let s = await r.run(items: [makeItem(.homebrewFormula, "hang"), makeItem(.homebrewFormula, "next")])
        #expect(Date().timeIntervalSince(start) < 10)
        #expect(status(s, "homebrewFormula:hang") == .failed(exitCode: nil, message: "Timed out after 1 s"))
        #expect(status(s, "homebrewFormula:next") == .done)
    }

    // abuse row: update all touching major/macOS
    @Test func notifyOnlyItemsNeverRunEvenIfPassedIn() async {
        let rig = Rig()
        let stub = StubRunner { _ in ok("") }
        let items = [makeItem(.npm, "major", notify: .major), makeItem(.macOS, "macos", notify: .macOS), makeItem(.npm, "ok")]
        let s = await rig.runner(stub).run(items: items)
        #expect(stub.calls.map(\.line) == ["npm install -g ok@1.1.0"])
        #expect(s?.items.count == 1)
    }

    // D-013: a major item runs only when it is the single requested item
    @Test func aSingleMajorItemRunsAlone() async {
        let rig = Rig()
        let stub = StubRunner { _ in ok("") }
        let s = await rig.runner(stub).run(items: [makeItem(.npm, "@nestjs/cli", notify: .major, current: "9.1.8", latest: "12.0.15")])
        #expect(stub.calls.map(\.line) == ["npm install -g @nestjs/cli@12.0.15"])
        #expect(s?.items.map(\.status) == [.done])
    }

    @Test func majorsStayOutOfAnyMultiItemRunAndMacOSNeverRuns() async {
        let rig = Rig()
        let stub = StubRunner { _ in ok("") }
        let s = await rig.runner(stub).run(items: [makeItem(.npm, "m1", notify: .major), makeItem(.pnpm, "m2", notify: .major)])
        #expect(stub.calls.isEmpty && s?.items.isEmpty == true)
        let mac = await rig.runner(stub).run(items: [makeItem(.macOS, "Tahoe", notify: .macOS)])
        #expect(stub.calls.isEmpty && mac?.items.isEmpty == true)
        // The same major item twice is still one item, so it runs once.
        let dup = makeItem(.npm, "m1", notify: .major)
        _ = await rig.runner(stub).run(items: [dup, dup])
        #expect(stub.calls.map(\.line) == ["npm install -g m1@1.1.0"])
    }

    // abuse row: command injection through a package name
    @Test func hostileNameFailsWithoutRunningAnything() async {
        let rig = Rig()
        let stub = StubRunner { _ in ok("") }
        let hostile = [";rm -rf ~", "$(x)", "`id`", "a b", "-flag", "x\ny"]
        let s = await rig.runner(stub).run(items: hostile.map { makeItem(.homebrewFormula, $0) })
        #expect(stub.calls.isEmpty)
        #expect(s?.items.count == hostile.count)
        for i in s?.items ?? [] {
            if case .failed(nil, let m?) = i.status { #expect(m.hasPrefix("Rejected")) } else { Issue.record("expected Failed, got \(i.status)") }
        }
    }

    @Test func secondRunAndCheckAreRejectedWhileRunningAndDuplicatesIgnored() async {
        let rig = Rig()
        let blocker = BlockingRunner()
        let r = rig.runner(blocker)
        let item = makeItem(.homebrewFormula, "wget")
        async let first = r.run(items: [item, item, item])   // duplicates inside one request collapse
        #expect(await waitUntil { blocker.calls.count == 1 })
        #expect(await r.isRunning)
        #expect(await r.run(items: [item]) == nil, "second run while active")
        #expect(await r.run(items: [makeItem(.npm, "other")]) == nil)
        #expect(await r.beginCheck() == false, "no check during an update")
        blocker.release()
        let summary = await first
        #expect(summary?.items.count == 1)
        #expect(blocker.calls.count == 1, "double Update ran the command once")
        #expect(await !r.isRunning)
        #expect(await r.beginCheck())
        #expect(await r.run(items: [item]) == nil, "no update during a check")
        await r.endCheck()
        #expect(await r.run(items: [item]) != nil)
    }

    @Test func stopAfterCurrentFinishesRunningItemAndSkipsTheRest() async {
        let rig = Rig()
        let blocker = BlockingRunner()
        let r = rig.runner(blocker)
        async let run = r.run(items: [makeItem(.homebrewFormula, "a"), makeItem(.homebrewFormula, "b"), makeItem(.npm, "c")])
        #expect(await waitUntil { blocker.calls.count == 1 })
        await r.stopAfterCurrent()
        blocker.release()
        let s = await run
        #expect(s?.stopped == true)
        #expect(status(s, "homebrewFormula:a") == .done)
        #expect(status(s, "homebrewFormula:b") == .skipped(reason: "Stopped"))
        #expect(status(s, "npm:c") == .skipped(reason: "Stopped"))
        #expect(blocker.calls.count == 1)
        #expect(await !r.isRunning)
    }

    @Test func progressStreamReportsStartedUpdatingDoneFinished() async {
        let rig = Rig()
        let r = rig.runner(StubRunner { _ in ok("") })
        let stream = await r.events()
        let collector = Task { () -> [RunEvent] in
            var seen: [RunEvent] = []
            for await e in stream { seen.append(e); if case .runFinished = e { break } }
            return seen
        }
        _ = await r.run(items: [makeItem(.homebrewFormula, "wget")])
        let events = await collector.value
        guard case .runStarted(let started)? = events.first else { Issue.record("no runStarted"); return }
        #expect(started.map(\.status) == [.queued])
        let statuses: [ItemStatus] = events.compactMap { if case .itemChanged(let s) = $0 { s.status } else { nil } }
        #expect(statuses == [.updating, .done])
        guard case .runFinished(let sum)? = events.last else { Issue.record("no runFinished"); return }
        #expect(sum.items.first?.status == .done)
    }

    @Test func installerNoteIsShownOnTheItem() async {
        let rig = Rig()
        let stub = StubRunner { _ in ok("==> Running installer\nThe install requires logging out now.\nok") }
        let s = await rig.runner(stub).run(items: [makeItem(.homebrewCask, "xquartz")])
        #expect(status(s, "homebrewCask:xquartz") == .done)
        #expect(s?.items.first?.note == "The install requires logging out now.")
        #expect(OutputAnalysis.installerNote(in: "Installer: this requires restart to finish") == "Installer: this requires restart to finish")
        #expect(OutputAnalysis.installerNote(in: "nothing special") == nil)
    }
}

@Suite("Runner: App Store")
struct RunnerAppStoreTests {
    private let item = UpdateItem(source: .appStore, name: "1356178125", displayName: "Outline", currentVersion: "1.22.3", latestVersion: "1.23.0", needsPassword: true)

    private func runWith(_ stub: StubRunner) async -> RunSummary? {
        let rig = Rig()
        let prompter = ScriptedPrompter([fakePW], repeatLast: true)
        let broker = PasswordBroker(prompter: prompter, askpassPath: TestPaths.askpass, baseDirectory: TestPaths.tempDir("b").path)
        // The stub never calls sudo, so the broker is only needed to allow the password item to run.
        return await rig.runner(stub, broker: broker).run(items: [item])
    }

    private func stub(update: CommandResult = ok(""), outdated: String = "", mdfind: String = "") -> StubRunner {
        StubRunner { call in
            if call.executable == "/usr/bin/sudo" { return update }
            if call.executable == "mas" { return ok(outdated) }
            if call.executable == "/usr/bin/mdfind" { return ok(mdfind) }
            return ok("")
        }
    }

    @Test func updateRunsThroughSudoAskpassMas() async {
        let s = stub()
        _ = await runWith(s)
        #expect(s.calls.first?.line == "/usr/bin/sudo -A /opt/homebrew/bin/mas update 1356178125")
    }

    @Test func notOutdatedAndOneCopyIsDone() async {
        let s = stub(mdfind: "/Applications/Outline.app\n")
        let r = await runWith(s)
        #expect(status(r, item.id) == .done)
        #expect(s.calls.map(\.line).contains("mas outdated --json"))
        #expect(s.calls.map(\.line).contains("/usr/bin/mdfind kMDItemAppStoreAdamID == 1356178125"))
    }

    @Test func stillOutdatedIsAWarningWithPaths() async {
        let s = stub(outdated: #"{"adamID":1356178125,"name":"Outline","version":"1.22.3","newVersion":"1.23.0"}"#, mdfind: "/Applications/Outline.app\n")
        let r = await runWith(s)
        guard case .warning(let m)? = status(r, item.id) else { Issue.record("expected Warning, got \(String(describing: status(r, item.id)))"); return }
        #expect(m.contains("/Applications/Outline.app"))
        #expect(m.lowercased().contains("outdated"))
    }

    @Test func duplicateCopiesAreAWarningWithBothPaths() async {
        let s = stub(mdfind: "/Applications/Outline.app\n/Applications/App.app\n")
        let r = await runWith(s)
        guard case .warning(let m)? = status(r, item.id) else { Issue.record("expected Warning"); return }
        #expect(m.contains("/Applications/Outline.app") && m.contains("/Applications/App.app"))
    }

    @Test(arguments: [
        "ISErrorDomain Code=3 \"No bag entry\" ... Could not find key 'buyProduct' in bag.",
        "Error Domain=NSURLErrorDomain Code=-1200 \"A TLS error caused the secure connection to fail.\"",
        "something -1200 something",
    ])
    func networkErrorsAreUnreachable(_ text: String) async {
        let s = stub(update: CommandResult(exitCode: 1, stderr: text))
        let r = await runWith(s)
        #expect(status(r, item.id) == .failed(exitCode: 1, message: "App Store unreachable - check VPN or connection"))
        #expect(!s.calls.map(\.line).contains("mas outdated --json"), "no post-check after a failed update")
    }

    @Test func plainFailureStaysAnExitCodeFailure() async {
        let r = await runWith(stub(update: CommandResult(exitCode: 1, stderr: "mas: something else")))
        #expect(status(r, item.id) == .failed(exitCode: 1, message: nil))
    }
}

@Suite("Runner: password flow with the real helper (no sudo)")
struct RunnerPasswordTests {
    /// `sh` plays sudo: it asks the helper, sends the answer to /dev/null (as sudo would consume it),
    /// and exits 1 when the helper refused.
    private func shAsksOnce(_ item: UpdateItem) -> UpdateCommand {
        UpdateCommand(executable: "/bin/sh", arguments: ["-c", "\"$SUDO_ASKPASS\" 'Password:' >/dev/null || exit 1; echo authenticated"])
    }
    private func shAsksThrice(_ item: UpdateItem) -> UpdateCommand {
        UpdateCommand(executable: "/bin/sh", arguments: ["-c",
            "for i in 1 2 3; do \"$SUDO_ASKPASS\" 'Password:' >/dev/null || exit 1; done; echo 'sudo: 3 incorrect password attempts' >&2; exit 1"])
    }
    private func broker(_ p: PasswordPrompter) -> PasswordBroker {
        // sh stands in for sudo (the helper's parent); everything else is the real kernel verification.
        PasswordBroker(prompter: p, askpassPath: TestPaths.askpass, baseDirectory: TestPaths.tempDir("b").path, verifier: KernelPeerVerifier(sudoPath: shellPath))
    }
    private func pwItems(_ names: String...) -> [UpdateItem] {
        names.map { UpdateItem(source: .homebrewCask, name: $0, currentVersion: "1", latestVersion: "2", needsPassword: true) }
    }

    @Test func passwordIsAskedOncePerRunForSeveralItems() async {
        let rig = Rig()
        let prompter = ScriptedPrompter([fakePW])
        let b = broker(prompter)
        let s = await rig.runner(ProcessRunner(), broker: b, builder: shAsksOnce).run(items: pwItems("one", "two", "three"))
        #expect(s?.items.map(\.status) == [.done, .done, .done])
        #expect(prompter.asks.count == 1)
        #expect(b.requestRecords.count == 3)
    }

    // abuse rows: wrong password 3 times
    @Test func threeWrongTriesSkipThatItemAndTheRemainingPasswordItems() async {
        let rig = Rig()
        let prompter = ScriptedPrompter(["w1", "w2", "w3"])
        let b = broker(prompter)
        let s = await rig.runner(ProcessRunner(), broker: b, builder: shAsksThrice).run(items: pwItems("one", "two", "three"))
        #expect(s?.items.map(\.status) == [.skipped(reason: "Wrong password 3 times"), .skipped(reason: "Wrong password 3 times"), .skipped(reason: "Wrong password 3 times")])
        #expect(prompter.asks.count == 3, "the other items never prompted")
        #expect(prompter.asks.map(\.wrong) == [false, true, true])
        #expect(b.passwordState == .failed)
        #expect(!b.isActive && !b.hasCachedPassword)
    }

    @Test func safeItemsAreNotBlockedByAFailedPassword() async {
        let rig = Rig()
        let b = broker(ScriptedPrompter(["w1", "w2", "w3"]))
        let items = pwItems("pw") + [makeItem(.npm, "safe")]
        let r = rig.runner(ProcessRunner(), broker: b, builder: { item in
            item.needsPassword ? self.shAsksThrice(item) : UpdateCommand(executable: "/bin/echo", arguments: ["ok"])
        })
        let s = await r.run(items: items)
        #expect(status(s, "npm:safe") == .done)
        #expect(status(s, "homebrewCask:pw") == .skipped(reason: "Wrong password 3 times"))
    }

    // abuse row: cancel
    @Test func cancelSkipsTheItemNotFailedAndLaterItemsAreNotPrompted() async {
        let rig = Rig()
        let prompter = ScriptedPrompter([nil])
        let b = broker(prompter)
        let s = await rig.runner(ProcessRunner(), broker: b, builder: shAsksOnce).run(items: pwItems("one", "two"))
        #expect(s?.items.map(\.status) == [.skipped(reason: "Password prompt cancelled"), .skipped(reason: "Password prompt cancelled")])
        #expect(prompter.asks.count == 1)
    }

    // abuse row: password in a log
    @Test func passwordNeverAppearsInAnyLogFile() async {
        let rig = Rig()
        let b = broker(ScriptedPrompter([fakePW]))
        let s = await rig.runner(ProcessRunner(), broker: b, builder: shAsksOnce).run(items: pwItems("one", "two"))
        #expect(s?.items.map(\.status) == [.done, .done])
        #expect(rig.logs().count == 2)
        #expect(!rig.allLogText().contains(fakePW))
        let snapshot = (try? String(contentsOf: rig.stateStore.fileURL, encoding: .utf8)) ?? ""
        #expect(!snapshot.contains(fakePW))
    }

    @Test func passwordItemsGetAskpassEnvSafeItemsDoNot() async {
        final class EnvSpy: CommandRunner, @unchecked Sendable {
            let lock = NSLock(); var seen: [String: Bool] = [:]
            func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval) async -> CommandResult {
                lock.withLock { seen[arguments.joined(separator: " ")] = environment["SUDO_ASKPASS"] != nil }
                return ok("")
            }
        }
        let rig = Rig()
        let spy = EnvSpy()
        let b = broker(ScriptedPrompter([fakePW]))
        _ = await rig.runner(spy, broker: b).run(items: [makeItem(.npm, "safe"), makeItem(.homebrewCask, "pk", password: true)])
        #expect(spy.seen["install -g safe@1.1.0"] == false)
        #expect(spy.seen["upgrade --cask pk"] == true)
    }

    // abuse row: password left behind
    @Test func brokerIsWipedAfterTheRunAndAfterStop() async {
        let rig = Rig()
        let b = broker(ScriptedPrompter([fakePW]))
        _ = await rig.runner(ProcessRunner(), broker: b, builder: shAsksOnce).run(items: pwItems("one"))
        #expect(!b.isActive && !b.hasCachedPassword && b.environment.isEmpty)

        // Stop after the first item: the password cached by item one is gone at the end of the run.
        let b2 = broker(ScriptedPrompter([fakePW]))
        let blocker = BlockingRunner()
        let r = rig.runner(blocker, broker: b2)
        async let run = r.run(items: [makeItem(.npm, "safe"), makeItem(.homebrewCask, "pk", password: true)])
        #expect(await waitUntil { blocker.calls.count == 1 })
        await r.stopAfterCurrent()
        blocker.release()
        let s = await run
        #expect(status(s, "homebrewCask:pk") == .skipped(reason: "Stopped"))
        #expect(!b2.isActive && !b2.hasCachedPassword)
    }

    @Test func passwordItemIsSkippedWhenNoBrokerOrBrokerCannotStart() async {
        let rig = Rig()
        let s = await rig.runner(StubRunner { _ in ok("") }).run(items: [makeItem(.homebrewCask, "pk", password: true)])
        #expect(status(s, "homebrewCask:pk") == .skipped(reason: "Password helper unavailable"))
        let bad = PasswordBroker(prompter: ScriptedPrompter([]), askpassPath: TestPaths.askpass, baseDirectory: "/nonexistent-dir-xyz")
        let s2 = await rig.runner(StubRunner { _ in ok("") }, broker: bad).run(items: [makeItem(.homebrewCask, "pk", password: true)])
        #expect(status(s2, "homebrewCask:pk") == .skipped(reason: "Password helper unavailable"))
    }
}

@Suite("Logs and run state")
struct LogAndStateTests {
    @Test func oneLogFilePerItemPerRunWithHeaderAndOutput() async throws {
        let rig = Rig()
        let stub = StubRunner { call in call.line.contains("bad") ? CommandResult(exitCode: 2, stdout: "out-bad", stderr: "err-bad") : ok("out-good") }
        let items = [makeItem(.homebrewFormula, "good"), makeItem(.homebrewFormula, "bad")]
        _ = await rig.runner(stub).run(items: items)
        _ = await rig.runner(stub).run(items: items)
        let logs = rig.logs()
        #expect(logs.count == 4, "one file per item per run, never overwritten")
        let bad = try #require(logs.first { $0.lastPathComponent.contains("bad") })
        let text = try String(contentsOf: bad, encoding: .utf8)
        #expect(text.contains("Source: homebrewFormula"))
        #expect(text.contains("Command: brew upgrade bad"))
        #expect(text.contains("Started: "))
        #expect(text.contains("Result: Failed"))
        #expect(text.contains("Exit code: 2"))
        #expect(text.contains("out-bad") && text.contains("err-bad"))
    }

    @Test func logOfAPathNamedItemStaysInsideTheLogDirectory() async {
        let rig = Rig()
        _ = await rig.runner(StubRunner { _ in ok("") }).run(items: [makeItem(.npm, "@scope/pkg")])
        let files = rig.logs()
        #expect(files.count == 1)
        #expect(files.first?.deletingLastPathComponent().standardizedFileURL == rig.logDir.standardizedFileURL)
    }

    @Test func logsOlderThan30DaysAreDeletedAtRunStart() async throws {
        let rig = Rig()
        let fm = FileManager.default
        let old = rig.logDir.appendingPathComponent("20250101-000000-old.log")
        let fresh = rig.logDir.appendingPathComponent("20260101-000000-fresh.log")
        let other = rig.logDir.appendingPathComponent("notes.txt")
        for u in [old, fresh, other] { fm.createFile(atPath: u.path, contents: Data("x".utf8)) }
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-31 * 86_400)], ofItemAtPath: old.path)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-29 * 86_400)], ofItemAtPath: fresh.path)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-90 * 86_400)], ofItemAtPath: other.path)
        _ = await rig.runner(StubRunner { _ in ok("") }).run(items: [makeItem(.npm, "x")])
        #expect(!fm.fileExists(atPath: old.path))
        #expect(fm.fileExists(atPath: fresh.path))
        #expect(fm.fileExists(atPath: other.path), "only .log files are pruned")
    }

    @Test func retentionUsesTheInjectedClock() throws {
        let dir = TestPaths.tempDir("clock")
        let f = dir.appendingPathComponent("a.log")
        FileManager.default.createFile(atPath: f.path, contents: Data())
        let future = LogStore(directory: dir, now: { Date().addingTimeInterval(40 * 86_400) })
        #expect(future.pruneOldLogs().map(\.lastPathComponent) == ["a.log"])
    }

    // abuse row: killed run -> Interrupted on next launch
    @Test func runStateIsPersistedWhileRunningAndRecoveredAsInterrupted() async throws {
        let rig = Rig()
        let blocker = BlockingRunner()
        let r = rig.runner(blocker)
        async let run = r.run(items: [makeItem(.homebrewFormula, "a"), makeItem(.npm, "b")])
        #expect(await waitUntil { blocker.calls.count == 1 })
        let mid = try #require(rig.stateStore.load())
        #expect(!mid.finished)
        #expect(mid.items.map(\.status) == [.updating, .queued])
        // "App killed": a fresh store instance reads the file the dead run left behind.
        let recovered = RunStateStore(directory: rig.stateDir).recoverInterrupted()
        #expect(recovered.map(\.status) == [.interrupted, .interrupted])
        #expect(recovered.map(\.item.name) == ["a", "b"])
        #expect(RunStateStore(directory: rig.stateDir).recoverInterrupted().isEmpty, "reported once")
        blocker.release()
        _ = await run
    }

    @Test func finishedRunLeavesNothingToRecover() async {
        let rig = Rig()
        _ = await rig.runner(StubRunner { _ in ok("") }).run(items: [makeItem(.npm, "a")])
        #expect(rig.stateStore.load()?.finished == true)
        #expect(rig.stateStore.recoverInterrupted().isEmpty)
        #expect(RunStateStore(directory: TestPaths.tempDir("none")).recoverInterrupted().isEmpty)
    }
}
