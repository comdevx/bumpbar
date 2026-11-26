import Testing
import Foundation
import BumpbarCore
@testable import BumpbarUI

struct LogContentTests {
    @Test func filterAndErrorsOnly() {
        let c = Fixtures_logContent()
        #expect(c.visibleLines(filter: "", errorsOnly: false).count == c.lines.count)
        #expect(c.visibleLines(filter: "", errorsOnly: true).allSatisfy { $0.kind == .error })
        #expect(c.visibleLines(filter: "WARN", errorsOnly: false).map(\.text) == ["npm warn deprecated"])
        #expect(c.visibleLines(filter: "warn", errorsOnly: true).isEmpty)
        #expect(c.firstErrorID == 2)
        #expect(c.fullText == "$ cmd\nnpm warn deprecated\nnpm error code EACCES\nnpm error path /x")
    }

    func Fixtures_logContent() -> LogContent {
        LogContent(title: "t", source: "s", command: "cmd", started: "", result: "Failed", isFailure: true, lines: [
            LogLine(id: 0, text: "$ cmd", kind: .command), LogLine(id: 1, text: "npm warn deprecated", kind: .plain),
            LogLine(id: 2, text: "npm error code EACCES", kind: .error), LogLine(id: 3, text: "npm error path /x", kind: .error)])
    }

    @Test func parsesCoreLogFiles() {
        let text = """
        Bumpbar update log
        Source: homebrewCask
        Item: ZeroTier One (1.16.1 -> 1.16.2)
        Command: brew upgrade --cask zerotier-one
        Started: 2026-11-26T02:05:12Z
        Result: Skipped: Password prompt cancelled
        Exit code: 1
        Note: The install requires logging out now.

        --- stdout ---
        ==> Upgrading
        --- stderr ---
        sudo: a password is required

        """
        let c = LogParser.parse(text)
        #expect(c?.title == "ZeroTier One: update skipped")
        #expect(c?.source == "Homebrew")
        #expect(c?.isFailure == false)
        #expect(c?.lines.map(\.text) == ["$ brew upgrade --cask zerotier-one", "==> Upgrading", "sudo: a password is required"])
        #expect(LogParser.parse("not a log") == nil)
    }

    @Test func failedResultCarriesExitCode() {
        let c = LogParser.parse("Bumpbar update log\nSource: npm\nItem: playwright (1 -> 2)\nCommand: npm i\nStarted: 2026-11-26T02:05:12Z\nResult: Failed\nExit code: 243\n\n--- stdout ---\n\n--- stderr ---\nnpm error boom\n")
        #expect(c?.result == "Failed, exit code 243")
        #expect(c?.isFailure == true)
        #expect(c?.lines.last?.kind == .error)
    }
}
