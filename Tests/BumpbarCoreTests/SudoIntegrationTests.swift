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
}
