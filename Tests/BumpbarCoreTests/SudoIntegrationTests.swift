import Foundation
import Testing
@testable import BumpbarCore

/// Real `sudo` with the real helper and broker. Needs no password: only the cancel and
/// wrong-password paths run, and `sudo -A -k /usr/bin/true` changes nothing on the system.
/// Run with `BUMPBAR_SUDO_INTEGRATION=1 swift test --filter SudoIntegrationTests`.
@Suite("Real sudo integration", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["BUMPBAR_SUDO_INTEGRATION"] == "1"))
struct SudoIntegrationTests {
    private let fakeWrong = "FAKE-wrong-password-for-sudo-test"

    private func rig(_ prompter: PasswordPrompter) -> (UpdateRunner, PasswordBroker, LogStore) {
        let logs = LogStore(directory: TestPaths.tempDir("sudo-logs"))
        let broker = PasswordBroker(prompter: prompter, askpassPath: TestPaths.askpass, baseDirectory: TestPaths.tempDir("sudo-b").path)
        let runner = UpdateRunner(
            runner: ProcessRunner(), broker: broker, logStore: logs,
            commandBuilder: { _ in UpdateCommand(executable: "/usr/bin/sudo", arguments: ["-A", "-k", "/usr/bin/true"]) })
        return (runner, broker, logs)
    }

    private func item(_ n: String) -> UpdateItem {
        UpdateItem(source: .homebrewCask, name: n, currentVersion: "1", latestVersion: "2", needsPassword: true)
    }

    private func logText(_ logs: LogStore) -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: logs.directory, includingPropertiesForKeys: nil)) ?? []
        return files.map { (try? String(contentsOf: $0, encoding: .utf8)) ?? "" }.joined(separator: "\n")
    }

    // (a) cancel path
    @Test func cancelPathSudoExits1ItemSkippedOneBrokerRequest() async {
        let prompter = ScriptedPrompter([nil])
        let (runner, broker, logs) = rig(prompter)
        let summary = await runner.run(items: [item("sudo-a1"), item("sudo-a2")])
        #expect(summary?.items.map(\.status) == [.skipped(reason: "Password prompt cancelled"), .skipped(reason: "Password prompt cancelled")])
        #expect(prompter.asks.count == 1)
        #expect(broker.requestRecords.count == 1, "exactly one broker request")
        let text = logText(logs)
        #expect(text.contains("Exit code: 1"), "sudo exit code 1")
        #expect(text.contains("no password was provided"))
        #expect(!broker.isActive)
    }

    // (b) wrong password path
    @Test func wrongPasswordPathThreeRequestsFromTheSameSudoPidThenFailed() async {
        let prompter = ScriptedPrompter([fakeWrong], repeatLast: true)
        let (runner, broker, logs) = rig(prompter)
        let summary = await runner.run(items: [item("sudo-b1"), item("sudo-b2")])
        let records = broker.requestRecords
        #expect(records.count == 3)
        #expect(Set(records.map(\.pid)).count == 1, "all three from the same sudo pid")
        #expect(records.map(\.attempt) == [1, 2, 3])
        #expect(prompter.asks.map(\.wrong) == [false, true, true])
        #expect(summary?.items.map(\.status) == [.skipped(reason: "Wrong password 3 times"), .skipped(reason: "Wrong password 3 times")])
        #expect(broker.passwordState == .failed)
        let text = logText(logs)
        #expect(text.contains("Exit code: 1"), "sudo exit code 1")
        #expect(text.contains("3 incorrect password attempts"))
        #expect(!text.contains(fakeWrong), "the password never reaches a log")
    }

    // (c) a same-user process that joins the child's process group must not get the password
    @Test func sudoJoiningTheChildsProcessGroupWithoutDescendingFromItIsRefused() async throws {
        let prompter = ScriptedPrompter(["FAKE-cached-password"], repeatLast: true)
        let broker = PasswordBroker(prompter: prompter, askpassPath: TestPaths.askpass, baseDirectory: TestPaths.tempDir("sudo-g").path)
        try broker.start()
        defer { broker.wipe() }
        broker.beginItem("grp")
        let pgid = Mutable<pid_t>(0)
        // The normal runner path registers the child; the child is harmless.
        let child = Task {
            await ProcessRunner().run(executable: "/bin/sleep", arguments: ["30"], environment: [:], timeout: 60,
                                      options: RunOptions(onSpawn: { pgid.set($0); broker.childStarted(pgid: $0) }))
        }
        defer { child.cancel() }
        #expect(await waitUntil { pgid.get() > 1 })
        // Seed the cache through the rule-level hook (no socket), as if the user had typed it.
        #expect(await broker.handleRequest(pid: 1, prompt: "P") == Array("FAKE-cached-password".utf8))
        let before = broker.refusedCount

        var fa: posix_spawn_file_actions_t? = nil
        posix_spawn_file_actions_init(&fa)
        defer { posix_spawn_file_actions_destroy(&fa) }
        var fds: [Int32] = [0, 0]
        #expect(pipe(&fds) == 0)
        posix_spawn_file_actions_adddup2(&fa, fds[1], 2)
        posix_spawn_file_actions_adddup2(&fa, fds[1], 1)
        posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0)
        var attr: posix_spawnattr_t? = nil
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, pgid.get())
        let env = ["SUDO_ASKPASS=" + (broker.environment["SUDO_ASKPASS"] ?? "")]
        var pid: pid_t = 0
        let argv = ["/usr/bin/sudo", "-A", "-k", "/usr/bin/true"]
        let rc: Int32 = withCStrings(argv) { a in withCStrings(env) { e in posix_spawn(&pid, "/usr/bin/sudo", &fa, &attr, a, e) } }
        close(fds[1])
        #expect(rc == 0)
        var out = [UInt8](); var buf = [UInt8](repeating: 0, count: 1024)
        while true { let n = read(fds[0], &buf, buf.count); if n <= 0 { break }; out.append(contentsOf: buf[0..<n]) }
        close(fds[0])
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        let text = String(decoding: out, as: UTF8.self)
        let exit1 = (status & 0x7f) == 0 && ((status >> 8) & 0xff) == 1
        #expect(exit1, "sudo exits 1")
        #expect(text.contains("no password was provided"), "got: \(text.contains("incorrect password") ? "incorrect password attempt (password was handed out)" : "other")")
        #expect(!text.contains("incorrect password"))
        #expect(broker.refusedCount > before, "the request was counted as refused")
        #expect(prompter.asks.count == 1, "no prompt for the attacker (only the seed)")
        #expect(broker.requestRecords.count == 1, "no served request besides the seed")
    }
}

private func withCStrings<R>(_ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> R) -> R {
    var ptrs: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) } + [nil]
    defer { for p in ptrs { free(p) } }
    return ptrs.withUnsafeMutableBufferPointer { body(UnsafePointer($0.baseAddress!)) }
}
