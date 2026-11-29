import Foundation
import Testing
@testable import BumpbarCore

/// Output reaches the item's log file while the command runs (the log window follows it); the final write is unchanged.
@Suite("Runner: streamed log output", .timeLimit(.minutes(2)))
struct StreamingLogTests {
    func readLog(_ dir: URL) -> String {
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "log" }
        return files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    @Test func outputIsInTheLogFileBeforeTheRunEnds() async throws {
        let logDir = TestPaths.tempDir("stream-logs")
        let flag = TestPaths.tempDir("stream-flag").appendingPathComponent("release")
        let runner = UpdateRunner(runner: ProcessRunner(), logStore: LogStore(directory: logDir), outputInterval: 0.05,
                                  commandBuilder: { _ in
            UpdateCommand(executable: "/bin/sh", arguments: ["-c", "echo out-$((20+22)); echo err-$((1+1)) >&2; while [ ! -e '\(flag.path)' ]; do sleep 0.02; done; echo end-$((3+4))"])
        })
        let run = Task { await runner.run(items: [makeItem(.homebrewFormula, "streamed")]) }
        let seen = await waitUntil { readLog(logDir).contains("out-42") }
        let midRun = readLog(logDir)
        // Always release the child, even when the assertion below fails, so a regression fails instead of hanging.
        FileManager.default.createFile(atPath: flag.path, contents: Data())
        let summary = await run.value

        #expect(seen, "output must be written to the log while the command is still running")
        #expect(midRun.contains("Result: running"))
        #expect(midRun.contains("err-2"), "stderr is streamed too")
        #expect(!midRun.contains("end-7"))
        let final = readLog(logDir)
        #expect(summary?.items.first?.status == .done)
        #expect(final.contains("Result: Done") && !final.contains("Result: running"))
        #expect(final.contains("out-42") && final.contains("end-7") && final.contains("err-2"))
    }

    @Test func aLateSnapshotNeverOverwritesTheFinalResult() throws {
        let dir = TestPaths.tempDir("stream-final")
        let log = LogStore(directory: dir).create(item: makeItem(.npm, "tool"), commandLine: "npm i", started: Date())
        let stream = LogStream(log: log)
        stream.snapshot(stdout: "partial", stderr: "")
        stream.finish(result: "Failed", exitCode: 3, note: nil, stdout: "full output", stderr: "boom")
        stream.snapshot(stdout: "late partial", stderr: "")
        let text = try String(contentsOf: log.url, encoding: .utf8)
        #expect(text.contains("Result: Failed") && text.contains("full output"))
        #expect(!text.contains("late partial") && !text.contains("Result: running"))
    }
}
