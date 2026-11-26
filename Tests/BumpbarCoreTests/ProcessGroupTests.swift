import Foundation
import Testing
@testable import BumpbarCore

/// Timeout must kill the whole process group, not only the direct child
/// (brew/npm children keep the output pipes open after the parent is gone).
@Suite("Process group timeout")
struct ProcessGroupTests {
    private let env = ["PATH": "/usr/bin:/bin"]

    private func timed(_ script: String, timeout: TimeInterval) async -> (CommandResult, TimeInterval) {
        let start = Date()
        let r = await ProcessRunner(killGrace: 1).run(executable: "/bin/sh", arguments: ["-c", script], environment: env, timeout: timeout)
        return (r, Date().timeIntervalSince(start))
    }

    @Test func grandchildHoldingPipesIsKilledOnTimeout() async {
        let (r, elapsed) = await timed("(sleep 20) & echo started; wait", timeout: 1)
        #expect(r.timedOut)
        #expect(elapsed < 5, "returned after \(elapsed)s")
        #expect(r.stdout.contains("started"))
    }

    @Test func parentExitedButGrandchildHoldsPipeIsStillBounded() async {
        let (r, elapsed) = await timed("(sleep 20) & echo started", timeout: 1)
        #expect(r.timedOut)
        #expect(elapsed < 5, "returned after \(elapsed)s")
    }

    @Test func backgroundChildAfterNormalExitDoesNotBlockUntilTimeout() async {
        let start = Date()
        let r = await ProcessRunner(killGrace: 1, drainGrace: 1)
            .run(executable: "/bin/sh", arguments: ["-c", "(sleep 20) & echo started"], environment: env, timeout: 60)
        #expect(!r.timedOut)
        #expect(r.exitCode == 0)
        #expect(r.stdout.contains("started"))
        #expect(Date().timeIntervalSince(start) < 6)
    }

    @Test func groupMembersAreActuallyDead() async throws {
        // The grandchild writes its pid to a file; after the timeout the pid must be gone.
        let pidFile = NSTemporaryDirectory() + "bumpbar-pg-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: pidFile) }
        let (r, _) = await timed("(sleep 30 & echo $! > \(pidFile); wait) & wait", timeout: 1)
        #expect(r.timedOut)
        let pid = Int32(try String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        #expect(pid > 0)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(kill(pid, 0) == -1, "grandchild \(pid) still alive")
    }

    @Test func normalCommandStillWorks() async {
        let r = await ProcessRunner().run(executable: "/bin/sh", arguments: ["-c", "echo out; echo err >&2; exit 3"], environment: env, timeout: 10)
        #expect(r.exitCode == 3)
        #expect(r.stdout == "out\n")
        #expect(r.stderr == "err\n")
        #expect(!r.timedOut)
    }

    @Test func missingExecutableIsNotFound() async {
        let r = await ProcessRunner().run(executable: "definitely-not-a-tool", arguments: [], environment: env, timeout: 5)
        #expect(r.notFound)
    }

    @Test func environmentIsExactlyWhatWasPassed() async {
        let r = await ProcessRunner().run(executable: "/usr/bin/env", arguments: [], environment: ["A": "1", "PATH": "/usr/bin"], timeout: 5)
        #expect(r.stdout.contains("A=1"))
        #expect(!r.stdout.contains("HOME="))
    }
}
