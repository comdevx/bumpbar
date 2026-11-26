import Foundation
import Testing
@testable import BumpbarCore

private let fakePW = "FAKE-test-password-1"
private let fakePW2 = "FAKE-test-password-2"

/// Rule and socket tests use the stub verifier; helper tests use the real kernel checks with a shell
/// standing in for sudo (`KernelPeerVerifier(sudoPath: shellPath)`).
private func makeBroker(_ prompter: PasswordPrompter, uid: uid_t = geteuid(), verifier: PeerVerifier = StubVerifier(), maxConnections: Int = 4) throws -> PasswordBroker {
    let b = PasswordBroker(prompter: prompter, askpassPath: TestPaths.askpass, baseDirectory: TestPaths.tempDir("broker").path, allowedUID: uid, verifier: verifier, maxConnections: maxConnections)
    try b.start()
    return b
}

@Suite("Password broker rules")
struct BrokerRuleTests {
    @Test func firstRequestPromptsThenPasswordIsCachedForLaterSudoProcesses() async throws {
        let prompter = ScriptedPrompter([fakePW])
        let b = try makeBroker(prompter)
        defer { b.wipe() }
        b.beginItem("Item A")
        let first = await b.handleRequest(pid: 100, prompt: "Password:")
        #expect(first == Array(fakePW.utf8))
        _ = b.endItem(success: true, stderr: "")
        b.beginItem("Item B")
        let second = await b.handleRequest(pid: 200, prompt: "Password:")   // a new sudo process in a later item
        #expect(second == Array(fakePW.utf8))
        #expect(prompter.asks == [.init(item: "Item A", wrong: false, attempt: 1)])
    }

    @Test func repeatFromSameSudoPidMeansWrongAndPromptsAgainWithFlag() async throws {
        let prompter = ScriptedPrompter([fakePW, fakePW2])
        let b = try makeBroker(prompter)
        defer { b.wipe() }
        b.beginItem("Item A")
        _ = await b.handleRequest(pid: 100, prompt: "Password:")
        let again = await b.handleRequest(pid: 100, prompt: "Password:")
        #expect(again == Array(fakePW2.utf8))
        #expect(prompter.asks.map(\.wrong) == [false, true])
        #expect(prompter.asks.map(\.attempt) == [1, 2])
    }

    // abuse row: wrong password 3 times
    @Test func threeWrongTriesFailTheRunAndNothingIsPromptedAfterwards() async throws {
        let prompter = ScriptedPrompter(["w1", "w2", "w3"])
        let b = try makeBroker(prompter)
        defer { b.wipe() }
        b.beginItem("Item A")
        for _ in 1...3 { _ = await b.handleRequest(pid: 100, prompt: "Password:") }
        #expect(prompter.asks.count == 3)
        #expect(b.endItem(success: false, stderr: "sudo: 3 incorrect password attempts") == .tooManyWrong)
        #expect(b.passwordState == .failed)
        #expect(!b.hasCachedPassword)
        b.beginItem("Item B")
        let next = await b.handleRequest(pid: 300, prompt: "Password:")
        #expect(next == nil)
        #expect(prompter.asks.count == 3, "no prompt after the run failed")
    }

    @Test func fourthTryInOneSudoProcessIsRefusedWithoutPrompt() async throws {
        let prompter = ScriptedPrompter(["w1", "w2", "w3", "w4"])
        let b = try makeBroker(prompter)
        defer { b.wipe() }
        b.beginItem("A")
        for _ in 1...3 { _ = await b.handleRequest(pid: 7, prompt: "Password:") }
        let fourth = await b.handleRequest(pid: 7, prompt: "Password:")
        #expect(fourth == nil)
        #expect(prompter.asks.count == 3)
        #expect(b.passwordState == .failed)
    }

    @Test func correctOnThirdTryIsNotAFailure() async throws {
        let prompter = ScriptedPrompter(["w1", "w2", fakePW])
        let b = try makeBroker(prompter)
        defer { b.wipe() }
        b.beginItem("A")
        for _ in 1...3 { _ = await b.handleRequest(pid: 7, prompt: "Password:") }
        #expect(b.endItem(success: true, stderr: "") == .normal)
        #expect(b.passwordState == .ready)
        #expect(b.hasCachedPassword)
    }

    // abuse row: cancel at the prompt
    @Test func cancelSkipsAndNoLaterPrompt() async throws {
        let prompter = ScriptedPrompter([nil])
        let b = try makeBroker(prompter)
        defer { b.wipe() }
        b.beginItem("A")
        #expect(await b.handleRequest(pid: 1, prompt: "Password:") == nil)
        #expect(b.endItem(success: false, stderr: "sudo: no password was provided") == .cancelled)
        #expect(b.passwordState == .cancelled)
        b.beginItem("B")
        #expect(await b.handleRequest(pid: 2, prompt: "Password:") == nil)
        #expect(prompter.asks.count == 1)
    }

    // abuse row: password left behind
    @Test func wipeZeroesPasswordAndClosesRun() async throws {
        let prompter = ScriptedPrompter([fakePW])
        let b = try makeBroker(prompter)
        b.beginItem("A")
        _ = await b.handleRequest(pid: 1, prompt: "Password:")
        let dir = try #require(b.runDirectoryPath)
        #expect(b.hasCachedPassword)
        b.wipe()
        #expect(!b.hasCachedPassword)
        #expect(!b.isActive)
        #expect(b.environment.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: dir))
        #expect(await b.handleRequest(pid: 1, prompt: "Password:") == nil)
        b.wipe()   // idempotent
    }

    @Test func wipeWhilePromptIsOpenDiscardsTheAnswer() async throws {
        final class Slow: PasswordPrompter, @unchecked Sendable {
            func promptForPassword(item: String, wrongPassword: Bool, attempt: Int) async -> [UInt8]? {
                try? await Task.sleep(nanoseconds: 300_000_000)
                return Array("FAKE-late".utf8)
            }
        }
        let b = try makeBroker(Slow())
        b.beginItem("A")
        async let result = b.handleRequest(pid: 1, prompt: "Password:")
        try await Task.sleep(nanoseconds: 100_000_000)
        b.wipe()
        #expect(await result == nil)
        #expect(!b.hasCachedPassword)
    }

    @Test func passwordWithNewlineIsRefused() async throws {
        let b = try makeBroker(ScriptedPrompter(["bad\npw"]))
        defer { b.wipe() }
        b.beginItem("A")
        #expect(await b.handleRequest(pid: 1, prompt: "Password:") == nil)
        #expect(!b.hasCachedPassword)
    }
}

@Suite("Password broker socket")
struct BrokerSocketTests {
    private func good(_ b: PasswordBroker, pid: Int = 4242) -> String {
        "\(PasswordBroker.wireMagic) \(activeToken(b)) \(pid)\nPassword:\n"
    }

    @Test func runDirectoryIsPrivateAndTokenIsLongAndUnique() throws {
        let b1 = try makeBroker(ScriptedPrompter([]))
        let b2 = try makeBroker(ScriptedPrompter([]))
        defer { b1.wipe(); b2.wipe() }
        let dir = try #require(b1.runDirectoryPath)
        let attrs = try FileManager.default.attributesOfItem(atPath: dir)
        #expect((attrs[.posixPermissions] as? Int) == 0o700)
        let sockAttrs = try FileManager.default.attributesOfItem(atPath: dir + "/" + PasswordBroker.socketName)
        #expect(((sockAttrs[.posixPermissions] as? Int) ?? 0) & 0o077 == 0)
        let t1 = activeToken(b1), t2 = activeToken(b2)
        #expect(t1.count >= 64)
        #expect(t1.allSatisfy { $0.isHexDigit })
        #expect(t1 != t2)
    }

    /// Regression (manual owner test 2026-11-26): a relative helper path made the per-run link
    /// dangle ("sudo: unable to run .../askpass-<token>: No such file or directory").
    @Test func relativeHelperPathStillGivesAWorkingLink() throws {
        let abs = TestPaths.askpass
        let cwd = FileManager.default.currentDirectoryPath
        let rel = abs.hasPrefix(cwd + "/") ? String(abs.dropFirst(cwd.count + 1)) : abs
        #expect(!rel.hasPrefix("/"), "test needs a relative path; cwd=\(cwd) helper=\(abs)")
        let b = PasswordBroker(prompter: ScriptedPrompter([]), askpassPath: rel, baseDirectory: TestPaths.tempDir("broker").path)
        try b.start()
        defer { b.wipe() }
        let dir = try #require(b.runDirectoryPath)
        let link = dir + "/" + PasswordBroker.linkPrefix + activeToken(b)
        #expect(FileManager.default.isExecutableFile(atPath: link))
    }

    @Test func missingHelperFailsAtStart() {
        let b = PasswordBroker(prompter: ScriptedPrompter([]), askpassPath: "/nonexistent/bumpbar-askpass", baseDirectory: TestPaths.tempDir("broker").path)
        #expect(throws: BrokerError.self) { try b.start() }
        b.wipe()
    }

    @Test func validRequestGetsThePassword() async throws {
        let b = try makeBroker(ScriptedPrompter([fakePW]))
        defer { b.wipe() }
        b.beginRunningItem("A")
        let reply = brokerRaw(socketPath: try #require(b.runDirectoryPath) + "/sock", send: good(b))
        #expect(reply == "OK\n" + fakePW)
    }

    // abuse row: another same-user process asks the socket
    @Test func wrongOrMissingTokenIsRefusedWithoutPrompt() async throws {
        let prompter = ScriptedPrompter([fakePW], repeatLast: true)
        let b = try makeBroker(prompter)
        defer { b.wipe() }
        b.beginRunningItem("A")
        let sock = try #require(b.runDirectoryPath) + "/sock"
        let wrong = String(repeating: "0", count: 64)
        #expect(brokerRaw(socketPath: sock, send: "\(PasswordBroker.wireMagic) \(wrong) 1\nPassword:\n") == "NO\n")
        #expect(brokerRaw(socketPath: sock, send: "\(PasswordBroker.wireMagic)  1\nPassword:\n") == "NO\n")
        #expect(brokerRaw(socketPath: sock, send: "\(PasswordBroker.wireMagic) \(activeToken(b).dropLast()) 1\nPassword:\n") == "NO\n")
        #expect(brokerRaw(socketPath: sock, send: "\(PasswordBroker.wireMagic) \(activeToken(b))x 1\nPassword:\n") == "NO\n")
        #expect(brokerRaw(socketPath: sock, send: "hello\n") == "NO\n")
        #expect(brokerRaw(socketPath: sock, send: "\(PasswordBroker.wireMagic) \(activeToken(b)) -5\nPassword:\n") == "NO\n")
        #expect(prompter.asks.isEmpty)
        #expect(b.requestRecords.isEmpty)
        #expect(b.refusedCount == 6)
    }

    @Test func tokenComparisonIsExactAndEmptyNeverMatches() throws {
        let b = try makeBroker(ScriptedPrompter([]))
        defer { b.wipe() }
        let t = activeToken(b)
        #expect(b.tokenMatches(t))
        #expect(!b.tokenMatches(""))
        #expect(!b.tokenMatches(String(t.dropLast())))
        #expect(!b.tokenMatches(t + "0"))
        var flipped = Array(t); flipped[63] = flipped[63] == "a" ? "b" : "a"
        #expect(!b.tokenMatches(String(flipped)))
        b.wipe()
        #expect(!b.tokenMatches(t))
    }

    @Test func peerFromAnotherUidIsRefused() async throws {
        let prompter = ScriptedPrompter([fakePW], repeatLast: true)
        let b = try makeBroker(prompter, uid: geteuid() &+ 1)
        defer { b.wipe() }
        b.beginRunningItem("A")
        #expect(brokerRaw(socketPath: try #require(b.runDirectoryPath) + "/sock", send: good(b)) == "NO\n")
        #expect(prompter.asks.isEmpty)
    }

    @Test func nothingWorksAfterTheRunEnded() async throws {
        let b = try makeBroker(ScriptedPrompter([fakePW], repeatLast: true))
        b.beginRunningItem("A")
        let sock = try #require(b.runDirectoryPath) + "/sock"
        let request = good(b)
        b.wipe()
        #expect(brokerRaw(socketPath: sock, send: request) == nil, "socket must be gone")
        #expect(!FileManager.default.fileExists(atPath: sock))
    }

    @Test func oldTokenDoesNotWorkInTheNextRun() async throws {
        let prompter = ScriptedPrompter([fakePW], repeatLast: true)
        let b = try makeBroker(prompter)
        let oldToken = activeToken(b)
        b.wipe()
        try b.start()
        defer { b.wipe() }
        b.beginRunningItem("A")
        let reply = brokerRaw(socketPath: try #require(b.runDirectoryPath) + "/sock", send: "\(PasswordBroker.wireMagic) \(oldToken) 9\nPassword:\n")
        #expect(reply == "NO\n")
        #expect(prompter.asks.isEmpty)
    }

    @Test func startTwiceWithoutWipeIsRejected() throws {
        let b = try makeBroker(ScriptedPrompter([]))
        defer { b.wipe() }
        #expect(throws: BrokerError.alreadyActive) { try b.start() }
    }
}

@Suite("askpass helper (real binary, no sudo)")
struct HelperTests {
    /// sh plays the role of sudo: the helper's parent is this sh process (`; exit $?` keeps sh from
    /// exec-ing the helper). The broker learns the child's pgid like the runner tells it.
    private func runHelper(_ broker: PasswordBroker, linkOverride: String? = nil, env: [String: String] = [:]) async -> CommandResult {
        var e = env
        e["SUDO_ASKPASS"] = linkOverride ?? broker.environment["SUDO_ASKPASS"] ?? "/nonexistent"
        return await ProcessRunner().run(executable: "/bin/sh", arguments: ["-c", "\"$SUDO_ASKPASS\" 'Password:'; r=$?; exit $r"], environment: e, timeout: 10,
                                         options: RunOptions(onSpawn: { broker.childStarted(pgid: $0) }))
    }

    @Test func helperPrintsPasswordAndNewlineThroughTheSymlinkChannelWithAnEmptyEnvironment() async throws {
        #expect(FileManager.default.isExecutableFile(atPath: TestPaths.askpass), "missing \(TestPaths.askpass)")
        let prompter = ScriptedPrompter([fakePW])
        let b = try makeBroker(prompter, verifier: KernelPeerVerifier(sudoPath: shellPath))
        defer { b.wipe() }
        b.beginItem("Item X")
        let r = await runHelper(b)
        #expect(r.exitCode == 0)
        #expect(r.stdout == fakePW + "\n")
        #expect(r.stderr.isEmpty)
        #expect(prompter.asks == [.init(item: "Item X", wrong: false, attempt: 1)])
    }

    @Test func cancelMeansExit1AndNoOutput() async throws {
        let b = try makeBroker(ScriptedPrompter([nil]), verifier: KernelPeerVerifier(sudoPath: shellPath))
        defer { b.wipe() }
        b.beginItem("Item X")
        let r = await runHelper(b)
        #expect(r.exitCode == 1)
        #expect(r.stdout.isEmpty)
        #expect(r.stderr.isEmpty)
    }

    @Test func helperSendsItsParentPidSoARepeatFromTheSameParentCountsAsWrong() async throws {
        let prompter = ScriptedPrompter(["w1", "w2", "w3"])
        let b = try makeBroker(prompter, verifier: KernelPeerVerifier(sudoPath: shellPath))
        defer { b.wipe() }
        b.beginItem("Item X")
        let script = "\"$SUDO_ASKPASS\" 'Password:' >/dev/null; \"$SUDO_ASKPASS\" 'Password:' >/dev/null; \"$SUDO_ASKPASS\" 'Password:' >/dev/null; exit 1"
        let r = await ProcessRunner().run(executable: "/bin/sh", arguments: ["-c", script],
                                          environment: ["SUDO_ASKPASS": b.environment["SUDO_ASKPASS"]!], timeout: 20,
                                          options: RunOptions(onSpawn: { b.childStarted(pgid: $0) }))
        #expect(r.exitCode == 1)
        let pids = Set(b.requestRecords.map(\.pid))
        #expect(pids.count == 1)
        #expect(b.requestRecords.map(\.attempt) == [1, 2, 3])
        #expect(b.endItem(success: false, stderr: "sudo: 3 incorrect password attempts") == .tooManyWrong)
    }

    @Test func wrongTokenInTheLinkNameIsRefused() async throws {
        let prompter = ScriptedPrompter([fakePW], repeatLast: true)
        let b = try makeBroker(prompter, verifier: KernelPeerVerifier(sudoPath: shellPath))
        defer { b.wipe() }
        b.beginItem("A")
        let dir = try #require(b.runDirectoryPath)
        let bad = dir + "/" + PasswordBroker.linkPrefix + String(repeating: "f", count: 64)
        try FileManager.default.createSymbolicLink(atPath: bad, withDestinationPath: TestPaths.askpass)
        let r = await runHelper(b, linkOverride: bad)
        #expect(r.exitCode == 1)
        #expect(r.stdout.isEmpty)
        #expect(prompter.asks.isEmpty)
    }

    @Test func helperRunDirectlyWithoutALinkExitsSilently() async {
        let r = await ProcessRunner().run(executable: TestPaths.askpass, arguments: ["Password:"], environment: [:], timeout: 10)
        #expect(r.exitCode == 1)
        #expect(r.stdout.isEmpty && r.stderr.isEmpty)
    }

    @Test func appGoneAfterTheRunMeansExit1() async throws {
        let b = try makeBroker(ScriptedPrompter([fakePW]), verifier: KernelPeerVerifier(sudoPath: shellPath))
        b.beginItem("A")
        let link = try #require(b.environment["SUDO_ASKPASS"])
        // Keep the link alive after wipe so the helper itself runs and finds no socket.
        let copy = TestPaths.tempDir("gone").path + "/" + (link as NSString).lastPathComponent
        try FileManager.default.createSymbolicLink(atPath: copy, withDestinationPath: TestPaths.askpass)
        b.wipe()
        let r = await runHelper(b, linkOverride: copy)
        #expect(r.exitCode == 1)
        #expect(r.stdout.isEmpty)
    }
}
