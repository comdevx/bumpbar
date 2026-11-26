import Testing
import Foundation
import BumpbarCore
@testable import BumpbarUI

/// Real end-to-end run, no stubs: needs `npm install -g ms@2.0.0` first. Gated by `BUMPBAR_E2E=1`.
@MainActor
struct E2ETests {
    nonisolated static let enabled = ProcessInfo.processInfo.environment["BUMPBAR_E2E"] == "1"

    func npm(_ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/npm")
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/bin:/bin"
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    func installedVersion() throws -> String? {
        let json = try npm(["ls", "-g", "ms", "--json"])
        guard let obj = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let deps = obj["dependencies"] as? [String: Any], let ms = deps["ms"] as? [String: Any] else { return nil }
        return ms["version"] as? String
    }

    @Test(.enabled(if: E2ETests.enabled)) func appModelChecksNpmAndUpdatesOnlyMs() async throws {
        let before = try installedVersion()
        #expect(before == "2.0.0", "run `npm install -g ms@2.0.0` first")

        let runner = ProcessRunner()
        let stateDir = FileManager.default.temporaryDirectory.appendingPathComponent("bumpbar-e2e-\(UUID().uuidString)")
        let updater = UpdateRunner(runner: runner, broker: nil, stateStore: RunStateStore(directory: stateDir))
        let model = AppModel(checker: SourceChecker(runner: runner), runner: updater, defaults: isolatedDefaults(), wakeDelay: 0)
        for s in SourceToggle.allCases where s != .npm { model.setEnabled(s, false) }

        await model.checkNow()
        let ms = try #require(model.allItems.first { $0.name == "ms" }, "ms not listed as outdated")
        #expect(ms.currentVersion == "2.0.0")
        let latest = ms.latestVersion
        let othersBefore = model.allItems.filter { $0.name != "ms" }.map(\.id)
        print("E2E before=\(before ?? "nil") latest=\(latest) otherOutdated=\(othersBefore.count)")

        await model.update(itemID: ms.id)
        let state = try #require(model.runItems.first)
        #expect(model.runItems.count == 1 && state.item.name == "ms")
        #expect(state.status == .done)

        let after = try installedVersion()
        #expect(after == latest)
        let logPath = try #require(state.logPath)
        #expect(FileManager.default.fileExists(atPath: logPath))
        let log = try String(contentsOfFile: logPath, encoding: .utf8)
        #expect(log.contains("Result: Done") && log.contains("npm install -g ms@\(latest)"))
        print("E2E after=\(after ?? "nil") log=\(logPath)")
        // The other outdated globals were not touched.
        #expect(model.allItems.filter { $0.name != "ms" }.map(\.id) == othersBefore)
    }
}
