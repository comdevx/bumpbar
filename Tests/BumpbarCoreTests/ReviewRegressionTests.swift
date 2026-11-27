import Foundation
import Testing
@testable import BumpbarCore

// Regression tests for the review of the password broker / runner (findings 1-8).
// Naming: F<finding>_<what>.

private let shAsSudo = KernelPeerVerifier(sudoPath: shellPath)

private func newBroker(_ prompter: PasswordPrompter, verifier: PeerVerifier = StubVerifier(), maxConnections: Int = 4, maxTries: Int = 3) throws -> PasswordBroker {
    let b = PasswordBroker(prompter: prompter, askpassPath: TestPaths.askpass, baseDirectory: TestPaths.tempDir("rr").path,
                           maxTries: maxTries, verifier: verifier, maxConnections: maxConnections)
    try b.start()
    return b
}

private func request(_ b: PasswordBroker, pid: Int = 4242) throws -> String? {
    brokerRaw(socketPath: try #require(b.runDirectoryPath) + "/sock", send: "\(PasswordBroker.wireMagic) \(activeToken(b)) \(pid)\nPassword:\n")
}

/// Prompter whose n-th call sleeps `delays[n]` ms and answers `answers[n]`.
final class TimedPrompter: PasswordPrompter, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private let plan: [(delayMs: UInt64, answer: String?)]
    private var _dismissed = 0
    init(_ plan: [(delayMs: UInt64, answer: String?)]) { self.plan = plan }
    var promptCount: Int { lock.withLock { calls } }
    var dismissCount: Int { lock.withLock { _dismissed } }
    func dismissPrompt() { lock.withLock { _dismissed += 1 } }
    func promptForPassword(item: String, wrongPassword: Bool, attempt: Int) async -> [UInt8]? {
        let step = lock.withLock { () -> (delayMs: UInt64, answer: String?) in
            defer { calls += 1 }
            return plan[min(calls, plan.count - 1)]
        }
        try? await Task.sleep(nanoseconds: step.delayMs * 1_000_000)
        return step.answer.map { Array($0.utf8) }
    }
}

// MARK: Finding 1 - verify the calling process

@Suite("F1 peer verification (real kernel checks)", .serialized)
struct PeerVerificationTests {
    @Test func F1_rawSocketClientWithTheRightTokenGetsNoPasswordAndNoPrompt() async throws {
        let prompter = ScriptedPrompter(["SECRET-pw-123"], repeatLast: true)
        let b = try newBroker(prompter, verifier: KernelPeerVerifier())
        defer { b.wipe() }
        b.beginRunningItem("A", pgid: getpgrp())   // even the "right" process group does not help
        #expect(try request(b) == "NO\n")
        #expect(prompter.asks.isEmpty)
        #expect(b.requestRecords.isEmpty)
        #expect(!b.hasCachedPassword)
    }

    @Test func F1_sameUserAttackerRunningTheLinkFromTheSymlinkDirectoryGetsNothing() async throws {
        // The attacker lists $TMPDIR, finds the link, runs it with an empty environment: its parent is
        // not sudo (here: this process), so nothing is served although the token is correct.
        let prompter = ScriptedPrompter(["SECRET-pw-123"], repeatLast: true)
        let b = try newBroker(prompter, verifier: KernelPeerVerifier())
        defer { b.wipe() }
        let link = try #require(b.environment["SUDO_ASKPASS"])
        b.beginItem("A")
        let r = await ProcessRunner().run(executable: link, arguments: ["Password:"], environment: [:], timeout: 10,
                                          options: RunOptions(onSpawn: { b.childStarted(pgid: $0) }))
        let r2 = await ProcessRunner().run(executable: "/bin/sh", arguments: ["-c", "\"$0\" 'Password:'; r=$?; exit $r", link], environment: [:], timeout: 10,
                                           options: RunOptions(onSpawn: { b.childStarted(pgid: $0) }))
        #expect(r.exitCode == 1 && r.stdout.isEmpty)
        #expect(r2.exitCode == 1 && r2.stdout.isEmpty, "parent is sh, not /usr/bin/sudo")
        #expect(prompter.asks.isEmpty)
    }

    @Test func F1_positiveControlHelperUnderTheExpectedParentAndGroupIsServed() async throws {
        let prompter = ScriptedPrompter(["FAKE-ok"])
        let b = try newBroker(prompter, verifier: shAsSudo)
        defer { b.wipe() }
        b.beginItem("A")
        let r = await ProcessRunner().run(executable: "/bin/sh", arguments: ["-c", "\"$SUDO_ASKPASS\" 'Password:'; r=$?; exit $r"],
                                          environment: ["SUDO_ASKPASS": b.environment["SUDO_ASKPASS"]!], timeout: 10,
                                          options: RunOptions(onSpawn: { b.childStarted(pgid: $0) }))
        #expect(r.stdout == "FAKE-ok\n")
    }

    @Test func F1_aCopyOfTheHelperAtAnotherPathIsRefusedEvenUnderTheRightParent() async throws {
        let prompter = ScriptedPrompter(["FAKE-ok"], repeatLast: true)
        let b = try newBroker(prompter, verifier: shAsSudo)
        defer { b.wipe() }
        b.beginItem("A")
        let other = TestPaths.tempDir("copy")
        let copy = other.appendingPathComponent("other-helper").path
        try FileManager.default.copyItem(atPath: TestPaths.askpass, toPath: copy)
        let link = other.appendingPathComponent(PasswordBroker.linkPrefix + activeToken(b)).path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: copy)
        try FileManager.default.createSymbolicLink(atPath: other.appendingPathComponent("sock").path, withDestinationPath: b.runDirectoryPath! + "/sock")
        let r = await ProcessRunner().run(executable: "/bin/sh", arguments: ["-c", "\"$SUDO_ASKPASS\" 'Password:'; r=$?; exit $r"],
                                          environment: ["SUDO_ASKPASS": link], timeout: 10,
                                          options: RunOptions(onSpawn: { b.childStarted(pgid: $0) }))
        #expect(r.exitCode == 1 && r.stdout.isEmpty)
        #expect(prompter.asks.isEmpty)
    }

    @Test func F1_sudoOutsideTheCurrentChildsProcessGroupIsRefused() async throws {
        let prompter = ScriptedPrompter(["FAKE-ok"], repeatLast: true)
        let b = try newBroker(prompter, verifier: shAsSudo)
        defer { b.wipe() }
        b.beginItem("A")
        let r = await ProcessRunner().run(executable: "/bin/sh", arguments: ["-c", "\"$SUDO_ASKPASS\" 'Password:'; r=$?; exit $r"],
                                          environment: ["SUDO_ASKPASS": b.environment["SUDO_ASKPASS"]!], timeout: 10,
                                          options: RunOptions(onSpawn: { _ in b.childStarted(pgid: 99_999) }))   // some other group
        #expect(r.exitCode == 1 && r.stdout.isEmpty)
        #expect(prompter.asks.isEmpty)
    }

    @Test func F1_noPasswordItemRunningMeansRefusedWithoutPrompt() async throws {
        let prompter = ScriptedPrompter(["FAKE-ok"], repeatLast: true)
        let b = try newBroker(prompter)   // the stub accepts every peer: only the broker's own rule can refuse
        defer { b.wipe() }
        #expect(try request(b) == "NO\n", "run started, no item yet")
        b.beginItem("A")
        #expect(try request(b) == "NO\n", "item begun but the child is not spawned yet")
        b.childStarted(pgid: 4242)
        #expect(try request(b) == "OK\nFAKE-ok")
        _ = b.endItem(success: true, stderr: "")
        #expect(try request(b) == "NO\n", "between items")
        #expect(prompter.asks.count == 1)
    }

    @Test func F1_brokerAsksTheVerifierForTheCurrentChildsGroup() async throws {
        let stub = StubVerifier()
        let b = try newBroker(ScriptedPrompter(["FAKE-ok"], repeatLast: true), verifier: stub)
        defer { b.wipe() }
        b.beginRunningItem("A", pgid: 31337)
        _ = try request(b)
        #expect(stub.pgidsAsked == [31337])
    }

    @Test func F1_peerRulesEachRuleAloneRefuses() {
        let helper = TestPaths.askpass
        let ok = { (peer: String?, parent: String?, pgid: pid_t, expected: pid_t) in
            PeerRules.accepts(peerPath: peer, helperPath: helper, parentPath: parent, sudoPath: "/usr/bin/sudo", parentPGID: pgid, expectedPGID: expected, descendsFromLeader: true)
        }
        #expect(ok(helper, "/usr/bin/sudo", 500, 500))
        #expect(!ok("/usr/bin/true", "/usr/bin/sudo", 500, 500), "peer is not the helper")
        #expect(!ok(nil, "/usr/bin/sudo", 500, 500), "peer path unknown")
        #expect(!ok(helper, "/bin/sh", 500, 500), "parent is not sudo")
        #expect(!ok(helper, nil, 500, 500), "parent path unknown")
        #expect(!ok(helper, "/usr/bin/sudo", 501, 500), "sudo is in another process group")
        #expect(!ok(helper, "/usr/bin/sudo", 0, 0), "no valid group")
        #expect(!PeerRules.accepts(peerPath: helper, helperPath: helper, parentPath: "/usr/bin/sudo", sudoPath: "/usr/bin/sudo",
                                   parentPGID: 500, expectedPGID: 500, descendsFromLeader: false), "same group but no ancestry")
    }

    @Test func F1b_ancestryWalkRequiresReachingTheLeader() {
        // pid -> ppid table. 500 = leader (brew), 600 = ruby, 700 = sudo; 900 = attacker's own shell.
        let table: [pid_t: pid_t] = [700: 600, 600: 500, 500: 100, 800: 900, 900: 1, 100: 1]
        let parent: (pid_t) -> pid_t? = { table[$0] }
        #expect(PeerRules.descends(from: 500, toLeader: 500, parentOf: parent), "sudo is the leader itself (mas)")
        #expect(PeerRules.descends(from: 700, toLeader: 500, parentOf: parent), "through an intermediate process (brew -> ruby -> sudo)")
        #expect(!PeerRules.descends(from: 800, toLeader: 500, parentOf: parent), "same pgid, unrelated ancestry")
        #expect(!PeerRules.descends(from: 700, toLeader: 1, parentOf: parent))
        #expect(!PeerRules.descends(from: 700, toLeader: 500, maxDepth: 1, parentOf: parent), "walk is bounded")
        let loop: [pid_t: pid_t] = [10: 11, 11: 10]
        #expect(!PeerRules.descends(from: 10, toLeader: 500) { loop[$0] }, "cycles terminate")
    }

    @Test func F1_helperPathIsComparedAfterResolvingSymlinks() throws {
        let dir = TestPaths.tempDir("lnk")
        let link = dir.appendingPathComponent("helper-link").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: TestPaths.askpass)
        #expect(PeerRules.accepts(peerPath: TestPaths.askpass, helperPath: link, parentPath: "/usr/bin/sudo", sudoPath: "/usr/bin/sudo", parentPGID: 7, expectedPGID: 7, descendsFromLeader: true))
    }

    // MARK: Finding 5 - counting keyed on the kernel's sudo identity

    @Test func F5_fakeClientPidsCannotExhaustTheTries() async throws {
        let prompter = ScriptedPrompter(["x"], repeatLast: true)
        let b = try newBroker(prompter, verifier: KernelPeerVerifier())
        defer { b.wipe() }
        b.beginRunningItem("A", pgid: getpgrp())
        for _ in 1...4 { _ = try request(b, pid: 99_999) }
        #expect(b.passwordState == .ready)
        #expect(prompter.asks.isEmpty)
    }

    @Test func F5_theMessagePidIsIgnoredAndTheKernelIdentityCounts() async throws {
        // Same kernel identity, different pids in the message: still the same sudo, so 2nd = retry.
        let prompter = ScriptedPrompter(["w1", "w2"], repeatLast: true)
        let b = try newBroker(prompter, verifier: StubVerifier(identity: { SudoIdentity(pid: 700, startSec: 5, startUsec: 6) }))
        defer { b.wipe() }
        b.beginRunningItem("A")
        _ = try request(b, pid: 11)
        _ = try request(b, pid: 22)
        #expect(prompter.asks.map(\.attempt) == [1, 2])
        #expect(prompter.asks.map(\.wrong) == [false, true])
    }

    @Test func F5_aReusedPidWithAnotherStartTimeIsAnotherSudo() async throws {
        let prompter = ScriptedPrompter(["w1", "w2"], repeatLast: true)
        let b = try newBroker(prompter)
        defer { b.wipe() }
        b.beginRunningItem("A")
        let first = await b.handleRequest(pid: 700, startSec: 1, prompt: "P")
        let second = await b.handleRequest(pid: 700, startSec: 2, prompt: "P")   // same pid, later start time
        #expect(first != nil && second != nil)
        #expect(prompter.asks.count == 1, "second is a new sudo: cached password, not a wrong retry")
        let third = await b.handleRequest(pid: 700, startSec: 2, prompt: "P")
        #expect(third != nil)
        #expect(prompter.asks.count == 2, "same pid + start time asking again is a retry")
        #expect(prompter.asks.last?.wrong == true)
    }
}

// MARK: Findings 2, 3, 4, 8 at broker level

@Suite("Review fixes: broker", .serialized)
struct BrokerReviewTests {
    // F2
    @Test func F2_wipeZeroesTheOwnedBufferInPlace() async throws {
        let b = try newBroker(ScriptedPrompter(["FAKE-secret-xyz"]))
        b.beginRunningItem("A")
        #expect(await b.handleRequest(pid: 1, prompt: "P") == Array("FAKE-secret-xyz".utf8))
        let live = b.ownedPasswordBuffer   // the live buffer, not a copy
        #expect(Array(live.prefix(15)) == Array("FAKE-secret-xyz".utf8))
        b.wipe()
        #expect(live.allSatisfy { $0 == 0 }, "buffer must be all zero after wipe")
        #expect(!b.hasCachedPassword)
    }

    @Test func F2_aWrongPasswordIsZeroedInPlaceWhenDropped() async throws {
        let b = try newBroker(ScriptedPrompter(["FAKE-wrong-long-answer", "FAKE-w2"]))
        defer { b.wipe() }
        b.beginRunningItem("A")
        _ = await b.handleRequest(pid: 1, prompt: "P")
        let live = b.ownedPasswordBuffer
        // Retry from the same sudo: the old answer is dropped and replaced in the same buffer.
        _ = await b.handleRequest(pid: 1, prompt: "P")
        #expect(Array(live.prefix(7)) == Array("FAKE-w2".utf8))
        #expect(!live.dropFirst(7).contains { $0 != 0 }, "no remains of the first answer")
    }

    @Test func F2_tooManyWrongZeroesTheBuffer() async throws {
        let b = try newBroker(ScriptedPrompter(["FAKE-w1", "FAKE-w2", "FAKE-w3"]))
        defer { b.wipe() }
        b.beginRunningItem("A")
        for _ in 1...3 { _ = await b.handleRequest(pid: 1, prompt: "P") }
        let live = b.ownedPasswordBuffer
        #expect(b.endItem(success: false, stderr: "sudo: 3 incorrect password attempts") == .tooManyWrong)
        #expect(live.allSatisfy { $0 == 0 })
    }

    // F3
    @Test func F3_correctOnThirdTryThenAnUnrelatedFailureIsNotTooManyWrong() async throws {
        let b = try newBroker(ScriptedPrompter(["w1", "w2", "GOOD"]))
        defer { b.wipe() }
        b.beginRunningItem("A")
        for _ in 1...3 { _ = await b.handleRequest(pid: 7, prompt: "P") }
        // sudo accepted GOOD, then brew failed for another reason (network): no sudo message in stderr.
        #expect(b.endItem(success: false, stderr: "Error: download failed\n") == .normal)
        #expect(b.passwordState == .ready)
        #expect(b.hasCachedPassword)
        b.beginRunningItem("B")   // the next item is not blocked
        #expect(await b.handleRequest(pid: 8, prompt: "P") == Array("GOOD".utf8))
    }

    @Test func F3_threeWrongWithSudosMessageIsTooManyWrongAndSingularMessageCounts() async throws {
        let b = try newBroker(ScriptedPrompter(["w1", "w2", "w3"]))
        defer { b.wipe() }
        b.beginRunningItem("A")
        for _ in 1...3 { _ = await b.handleRequest(pid: 7, prompt: "P") }
        #expect(b.endItem(success: false, stderr: "Sorry, try again.\nsudo: 3 incorrect password attempts\n") == .tooManyWrong)
        #expect(b.passwordState == .failed)
        #expect(!b.hasCachedPassword)
    }

    @Test func F3_singularSudoMessageCountsWithOneTry() async throws {
        let b = try newBroker(ScriptedPrompter(["w1"]), maxTries: 1)
        defer { b.wipe() }
        b.beginRunningItem("A")
        _ = await b.handleRequest(pid: 7, prompt: "P")
        #expect(b.endItem(success: false, stderr: "sudo: 1 incorrect password attempt\n") == .tooManyWrong)
        #expect(b.passwordState == .failed)
        #expect(!b.hasCachedPassword)
    }

    // F4
    @Test func F4_promptOpenAtItemEndDoesNotBlockTheNextItemAndItsLateAnswerIsDropped() async throws {
        let prompter = TimedPrompter([(800, "STALE-pw"), (0, "FRESH-pw")])
        let b = try newBroker(prompter)
        defer { b.wipe() }
        b.beginRunningItem("A")
        let late = Task { await b.handleRequest(pid: 1, prompt: "P") }
        #expect(await waitUntil { prompter.promptCount == 1 }, "item A's prompt opened")
        _ = b.endItem(success: false, stderr: "")
        #expect(prompter.dismissCount == 1, "the open prompt is dismissed")
        b.beginRunningItem("B")
        let next = await b.handleRequest(pid: 2, prompt: "P")
        #expect(next == Array("FRESH-pw".utf8), "item B gets its own prompt, not a NO")
        #expect(await late.value == nil)
        #expect(b.passwordCopy == Array("FRESH-pw".utf8), "the stale answer did not replace or join the cache")
        #expect(b.passwordState == .ready)
    }

    @Test func F4_staleCancelFromAnEarlierItemDoesNotCancelTheRun() async throws {
        let prompter = TimedPrompter([(500, nil), (0, "FRESH-pw")])
        let b = try newBroker(prompter)
        defer { b.wipe() }
        b.beginRunningItem("A")
        let late = Task { await b.handleRequest(pid: 1, prompt: "P") }
        #expect(await waitUntil { prompter.promptCount == 1 }, "item A's prompt opened")
        _ = b.endItem(success: false, stderr: "")
        b.beginRunningItem("B")
        _ = await b.handleRequest(pid: 2, prompt: "P")
        _ = await late.value
        #expect(b.passwordState == .ready)
    }

    @Test func F4_concurrentRequestsOfTheCurrentItemWaitForTheOnePrompt() async throws {
        let prompter = TimedPrompter([(300, "SHARED-pw")])
        let b = try newBroker(prompter)
        defer { b.wipe() }
        b.beginRunningItem("A")
        async let one = b.handleRequest(pid: 1, prompt: "P")
        #expect(await waitUntil { prompter.promptCount == 1 }, "the first request opened the prompt")
        async let two = b.handleRequest(pid: 2, prompt: "P")
        let (r1, r2) = await (one, two)
        #expect(r1 == Array("SHARED-pw".utf8))
        #expect(r2 == Array("SHARED-pw".utf8), "the second request waits instead of getting NO")
        #expect(prompter.promptCount == 1)
    }

    @Test func F4_waitersAreReleasedWithNoWhenTheItemEnds() async throws {
        let prompter = TimedPrompter([(600, "LATE-pw")])
        let b = try newBroker(prompter)
        defer { b.wipe() }
        b.beginRunningItem("A")
        async let one = b.handleRequest(pid: 1, prompt: "P")
        #expect(await waitUntil { prompter.promptCount == 1 }, "the first request opened the prompt")
        async let two = b.handleRequest(pid: 2, prompt: "P")
        #expect(await waitUntil { b.promptWaiterCount == 1 }, "the second request waits for that prompt")
        _ = b.endItem(success: false, stderr: "")
        let (r1, r2) = await (one, two)
        #expect(r1 == nil && r2 == nil)
        #expect(!b.hasCachedPassword)
    }

    // F8
    @Test func F8_concurrentConnectionsAreCappedAndExtrasRefusedAtOnce() async throws {
        let prompter = ScriptedPrompter(["FAKE-ok"], repeatLast: true)
        let b = try newBroker(prompter, maxConnections: 2)
        defer { b.wipe() }
        b.beginRunningItem("A")
        let sock = try #require(b.runDirectoryPath) + "/sock"
        let idle1 = try #require(rawConnect(socketPath: sock))
        let idle2 = try #require(rawConnect(socketPath: sock))
        #expect(await waitUntil { b.openConnectionCount == 2 }, "both are admitted and wait for a request line")
        let start = Date()
        let third = brokerRaw(socketPath: sock, send: "\(PasswordBroker.wireMagic) \(activeToken(b)) 1\nPassword:\n")
        #expect(third == "NO\n")
        #expect(Date().timeIntervalSince(start) < 2, "refused immediately, not after the idle read timeout")
        #expect(prompter.asks.isEmpty)
        close(idle1); close(idle2)
        #expect(await waitUntil { b.openConnectionCount == 0 }, "both slots are released")
        let again = try request(b)
        #expect(again == "OK\nFAKE-ok", "slots are free again, got \(String(describing: again)) refused=\(b.refusedCount)")
    }
}

// MARK: Finding 6 - timeout under sudo

@Suite("F6 timeout under sudo", .serialized)
struct TimeoutUnderSudoTests {
    private let env = ["PATH": "/usr/bin:/bin"]

    @Test func F6_runnerCallsTheTimeoutHookAndTheHookCanFinishTheRun() async throws {
        // The "root child" ignores SIGTERM (like a process the runner may not signal); the hook kills it.
        let pidFile = NSTemporaryDirectory() + "bumpbar-f6-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: pidFile) }
        final class Hits: @unchecked Sendable { let l = NSLock(); var n = 0 }
        let hits = Hits()
        let hook: @Sendable () -> Bool = {
            hits.l.withLock { hits.n += 1 }
            let pid = Int32((try? String(contentsOfFile: pidFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
            return pid > 0 && kill(pid, SIGKILL) == 0
        }
        let start = Date()
        let r = await ProcessRunner(killGrace: 1).run(
            executable: "/bin/sh", arguments: ["-c", "trap '' TERM; sleep 30 & echo $! > \(pidFile); wait"],
            environment: env, timeout: 1, options: RunOptions(onTimeout: hook, timeoutEscalationWait: 10))
        #expect(hits.n == 1)
        #expect(r.timedOut)
        #expect(!r.stillRunning)
        #expect(Date().timeIntervalSince(start) < 6)
    }

    @Test func F6_ifTheHookCannotStopItTheRunnerGivesUpAfterTheWaitAndNeverSigkillsTheGroup() async throws {
        let pidBox = Mutable<pid_t>(0)
        let hook: @Sendable () -> Bool = { true }   // "sudo was signalled", but the child ignores it
        let start = Date()
        let r = await ProcessRunner(killGrace: 1).run(
            executable: "/bin/sh", arguments: ["-c", "trap '' TERM; while :; do sleep 1; done"],
            environment: env, timeout: 1,
            options: RunOptions(onSpawn: { pidBox.set($0) }, onTimeout: hook, timeoutEscalationWait: 2))
        let elapsed = Date().timeIntervalSince(start)
        #expect(r.timedOut)
        #expect(r.stillRunning, "the child survived: reported, not hidden")
        #expect(elapsed >= 2.5 && elapsed < 8, "waited the escalation time, then gave up (\(elapsed)s)")
        #expect(kill(pidBox.get(), 0) == 0, "no SIGKILL was sent to the group (it could orphan a root child)")
        killpg(pidBox.get(), SIGKILL)   // test cleanup
    }

    @Test func F6_withoutAHookTheGroupIsStillKilledAsBefore() async {
        let r = await ProcessRunner(killGrace: 1).run(executable: "/bin/sh", arguments: ["-c", "trap '' TERM; sleep 30"],
                                                       environment: env, timeout: 1, options: RunOptions(onSpawn: { _ in }))
        #expect(r.timedOut)
        #expect(!r.stillRunning)
    }

    @Test func F6_brokerSignalsOnlyTheRegisteredSudoWithMatchingStartTime() async throws {
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { if sleeper.isRunning { sleeper.terminate() } }
        let pid = sleeper.processIdentifier
        let live = Mutable<(sec: Int64, usec: Int64)?>((10, 20))
        let b = try newBroker(ScriptedPrompter(["FAKE-ok"], repeatLast: true),
                              verifier: StubVerifier(startTime: { $0 == pid ? live.get() : nil }))
        defer { b.wipe() }
        b.beginRunningItem("A")
        #expect(!b.terminateCurrentSudo(), "nobody asked yet: nothing to signal")
        _ = await b.handleRequest(pid: pid, startSec: 10, prompt: "P")   // registers (pid, start 10.20 -> usec 0 here)
        live.set((99, 0))   // the pid now belongs to a different process (reused)
        #expect(!b.terminateCurrentSudo())
        #expect(sleeper.isRunning, "a reused pid must not be signalled")
        live.set((10, 0))
        #expect(b.terminateCurrentSudo())
        sleeper.waitUntilExit()
        #expect(sleeper.terminationReason == .uncaughtSignal && sleeper.terminationStatus == SIGTERM)
    }

    @Test func F6_runnerWiresTheBrokerIntoTheChildAndSkipsLaterPasswordItemsAfterAStuckOne() async throws {
        let logs = LogStore(directory: TestPaths.tempDir("f6logs"))
        let stub = StubVerifier()
        let b = PasswordBroker(prompter: ScriptedPrompter(["FAKE-ok"], repeatLast: true), askpassPath: TestPaths.askpass,
                               baseDirectory: TestPaths.tempDir("f6").path, verifier: stub)
        final class Seen: @unchecked Sendable { let l = NSLock(); var onSpawn = false; var onTimeout = false; var count = 0 }
        let seen = Seen()
        let runner = OptionsStubRunner { call, options in
            seen.l.withLock { seen.count += 1; seen.onSpawn = options.onSpawn != nil; seen.onTimeout = options.onTimeout != nil }
            options.onSpawn?(31337)
            if call.arguments.contains("stuck") {
                return CommandResult(exitCode: 143, timedOut: true, stillRunning: true)
            }
            return CommandResult(exitCode: 0)
        }
        let ur = UpdateRunner(runner: runner, broker: b, logStore: logs,
                              commandBuilder: { UpdateCommand(executable: "/usr/bin/sudo", arguments: [$0.name]) })
        func pw(_ n: String) -> UpdateItem { UpdateItem(source: .homebrewCask, name: n, currentVersion: "1", latestVersion: "2", needsPassword: true) }
        let s = await ur.run(items: [makeItem(.npm, "safe"), pw("stuck"), pw("later")])
        #expect(s?.items.first { $0.item.name == "safe" }?.status == .done)
        if case .warning(let m)? = s?.items.first(where: { $0.item.name == "stuck" })?.status {
            #expect(m.contains("may still be running"))
        } else { Issue.record("stuck item must be a Warning") }
        #expect(s?.items.first { $0.item.name == "later" }?.status == .skipped(reason: "An earlier update may still be running"))
        #expect(seen.count == 2, "no second sudo was started")
        #expect(seen.onSpawn && seen.onTimeout)
        #expect(!b.isActive && !b.hasCachedPassword)
    }
}

// MARK: Finding 8 - Stop and external wipe

@Suite("F8 stop and wipe", .serialized)
struct StopAndWipeTests {
    private func pw(_ n: String) -> UpdateItem { UpdateItem(source: .homebrewCask, name: n, currentVersion: "1", latestVersion: "2", needsPassword: true) }
    private func rig(_ blocker: CommandRunner, _ b: PasswordBroker) -> UpdateRunner {
        UpdateRunner(runner: blocker, broker: b, logStore: LogStore(directory: TestPaths.tempDir("f8logs")),
                     commandBuilder: { UpdateCommand(executable: "/usr/bin/true", arguments: [$0.name]) })
    }

    @Test func F8_stopWipesThePasswordAtOnceAndSkipsTheRemainingPasswordItems() async throws {
        let b = PasswordBroker(prompter: ScriptedPrompter(["FAKE-ok"], repeatLast: true), askpassPath: TestPaths.askpass,
                               baseDirectory: TestPaths.tempDir("f8").path, verifier: StubVerifier())
        let blocker = BlockingRunner()
        let r = rig(blocker, b)
        async let run = r.run(items: [pw("one"), pw("two")])
        #expect(await waitUntil { blocker.calls.count == 1 })
        #expect(await b.handleRequest(pid: 1, prompt: "P") != nil)
        #expect(b.hasCachedPassword)
        await r.stopAfterCurrent()
        // Before the running item has even finished:
        #expect(!b.hasCachedPassword && !b.isActive, "Stop wipes at once")
        blocker.release()
        let s = await run
        #expect(s?.items.map(\.status) == [.done, .skipped(reason: "Stopped")])
    }

    @Test func F8_anExternalWipeMakesTheNextPasswordItemsSkippedNotFailed() async throws {
        let b = PasswordBroker(prompter: ScriptedPrompter(["FAKE-ok"], repeatLast: true), askpassPath: TestPaths.askpass,
                               baseDirectory: TestPaths.tempDir("f8").path, verifier: StubVerifier())
        let blocker = BlockingRunner()
        let r = rig(blocker, b)
        async let run = r.run(items: [pw("one"), pw("two"), pw("three")])
        #expect(await waitUntil { blocker.calls.count == 1 })
        b.wipe()   // e.g. app quit handler or another component
        blocker.release()
        let s = await run
        #expect(s?.items.map(\.status) == [.done, .skipped(reason: "Password cleared"), .skipped(reason: "Password cleared")])
        #expect(blocker.calls.count == 1, "no command was started for the skipped items")
    }
}


// MARK: Finding 2 - a prompter that ignores dismissPrompt() cannot hold a request

/// First call never returns (ignores cancellation and dismissPrompt); later calls answer.
final class HangingPrompter: PasswordPrompter, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    var promptCount: Int { lock.withLock { calls } }
    func promptForPassword(item: String, wrongPassword: Bool, attempt: Int) async -> [UInt8]? {
        let n = lock.withLock { () -> Int in calls += 1; return calls }
        if n == 1 { await withCheckedContinuation { (_: CheckedContinuation<Void, Never>) in } }
        return Array("LATER-pw".utf8)
    }
}

@Suite("F2b prompter independence", .serialized)
struct PrompterIndependenceTests {
    @Test func F2b_endItemResolvesARequestWhoseCallerNeverReturns() async throws {
        let prompter = HangingPrompter()
        let b = try newBroker(prompter)
        defer { b.wipe() }
        b.beginRunningItem("A")
        let req = Task { await b.handleRequest(pid: 1, prompt: "P") }
        #expect(await waitUntil { prompter.promptCount == 1 })
        _ = b.endItem(success: false, stderr: "")
        #expect(await req.value == nil)
        #expect(b.passwordState == .ready, "a dropped prompt is not a user cancel")
        b.beginRunningItem("B")
        #expect(await b.handleRequest(pid: 2, prompt: "P") == Array("LATER-pw".utf8), "a later item can still prompt")
    }

    @Test func F2b_wipeResolvesAHungPromptAndTheConnectionSlotIsFreed() async throws {
        let prompter = HangingPrompter()
        let b = try newBroker(prompter, maxConnections: 1)
        defer { b.wipe() }
        b.beginRunningItem("A")
        let reply = Task.detached { try request(b) }
        #expect(await waitUntil { prompter.promptCount == 1 })
        _ = b.endItem(success: false, stderr: "")
        #expect(try await reply.value == "NO\n")
        b.beginRunningItem("B")
        // The single slot is free again: a new request is served, not refused over the cap.
        #expect(try request(b) == "OK\nLATER-pw")
        // And wipe alone resolves a hung prompt.
        let b2 = try newBroker(HangingPrompter())
        b2.beginRunningItem("A")
        let r2 = Task { await b2.handleRequest(pid: 1, prompt: "P") }
        try await Task.sleep(nanoseconds: 100_000_000)
        b2.wipe()
        #expect(await r2.value == nil)
    }
}
