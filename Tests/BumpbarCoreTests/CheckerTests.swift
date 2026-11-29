import Foundation
import Testing
@testable import BumpbarCore

private let home = "/Users/test"

/// Brew stub backed by the captured fixtures.
private func brewStub(existingApps: Set<String>, extra: @escaping @Sendable (Call) -> CommandResult? = { _ in nil }) throws -> (StubRunner, SourceChecker) {
    let outdated = try Fixture.text("brew-outdated.json")
    var casks: [String: String] = [:]
    for t in ["zerotier-one", "xquartz", "microsoft-auto-update", "neohtop", "tiled", "jupyterlab-app", "adobe-creative-cloud", "aladin"] {
        casks[t] = try Fixture.text("cask-\(t).json")
    }
    let anydeskErr = try Fixture.text("cask-anydesk.stderr.txt")
    let casksCopy = casks
    let runner = StubRunner { call in
        if let r = extra(call) { return r }
        guard call.executable == "brew" else { return CommandResult(exitCode: 127, notFound: true) }
        if call.arguments == ["update"] { return ok("") }
        if call.arguments == SourceChecker.brewOutdatedArguments { return ok(outdated) }
        if call.arguments.starts(with: ["info", "--cask", "--json=v2"]), let token = call.arguments.last {
            if token == "anydesk" { return CommandResult(exitCode: 1, stderr: anydeskErr) }
            if let j = casksCopy[token] { return ok(j) }
        }
        return CommandResult(exitCode: 1, stderr: "unexpected \(call.line)")
    }
    let checker = SourceChecker(runner: runner, homeDirectory: home, fileExists: { existingApps.contains($0) }, refreshHomebrewIndex: false)
    return (runner, checker)
}

@Suite("Homebrew check")
struct HomebrewCheckTests {
    @Test func neverGreedyAndOneTokenPerInfoCall() async throws {
        let (runner, checker) = try brewStub(existingApps: ["/Applications/NeoHtop.app", "/Applications/Tiled.app"])
        _ = await checker.check(.homebrew)
        let calls = runner.calls
        #expect(calls.allSatisfy { !$0.line.contains("greedy") })
        #expect(calls.first?.arguments == ["outdated", "--json=v2"])
        let infoCalls = calls.filter { $0.arguments.first == "info" }
        #expect(infoCalls.count == 4)
        for c in infoCalls {
            #expect(c.arguments.dropLast() == ["info", "--cask", "--json=v2"])
            #expect(!c.arguments.last!.contains(" "))
        }
        #expect(Set(infoCalls.map { $0.arguments.last! }) == ["anydesk", "jupyterlab-app", "neohtop", "tiled"])
    }

    @Test func staleDroppedBrokenIsolated() async throws {
        let (_, checker) = try brewStub(existingApps: ["/Applications/NeoHtop.app", "/Applications/Tiled.app"])
        let r = await checker.check(.homebrew)
        #expect(r.status == .ok)
        let names = r.items.map(\.name)
        #expect(!names.contains("jupyterlab-app"))   // app missing: stale record
        #expect(!names.contains("anydesk"))           // broken: reported as issue
        #expect(names.contains("neohtop") && names.contains("tiled"))
        #expect(r.items.filter { $0.source == .homebrewFormula }.count == 7)
        #expect(r.items.count == 9)
        let issue = try #require(r.issues.first)
        #expect(r.issues.count == 1 && issue.subject == "anydesk")
        #expect(issue.message.contains("strptime"))
    }

    @Test func appInUserApplicationsCounts() async throws {
        let (_, checker) = try brewStub(existingApps: ["\(home)/Applications/NeoHtop.app"])
        let r = await checker.check(.homebrew)
        #expect(r.items.map(\.name).contains("neohtop"))
        #expect(!r.items.map(\.name).contains("tiled"))
    }

    @Test func passwordFlagFromArtifacts() async throws {
        let json = """
        {"formulae":[],"casks":[
          {"name":"zerotier-one","installed_versions":["1.16.1"],"current_version":"1.16.2","pinned":false},
          {"name":"adobe-creative-cloud","installed_versions":["1"],"current_version":"2","pinned":false},
          {"name":"neohtop","installed_versions":["1.2.0"],"current_version":"1.3.0","pinned":false}]}
        """
        let (_, checker) = try brewStub(existingApps: ["/Applications/NeoHtop.app"], extra: { call in
            call.arguments == SourceChecker.brewOutdatedArguments ? ok(json) : nil
        })
        let r = await checker.check(.homebrew)
        let pw = Dictionary(uniqueKeysWithValues: r.items.map { ($0.name, $0.needsPassword) })
        #expect(pw == ["zerotier-one": true, "adobe-creative-cloud": true, "neohtop": false])
        #expect(r.items.allSatisfy { $0.source == .homebrewCask && $0.notifyOnly == nil })
    }

    @Test func hostileNamesNeverReachArgv() async throws {
        let json = """
        {"formulae":[
          {"name":";rm -rf ~","installed_versions":["1"],"current_version":"2","pinned":false},
          {"name":"-evil","installed_versions":["1"],"current_version":"2","pinned":false},
          {"name":"good","installed_versions":["1"],"current_version":"2","pinned":false}],
         "casks":[{"name":"$(x)","installed_versions":["1"],"current_version":"2","pinned":false}]}
        """
        let (runner, checker) = try brewStub(existingApps: [], extra: { call in
            call.arguments == SourceChecker.brewOutdatedArguments ? ok(json) : nil
        })
        let r = await checker.check(.homebrew)
        #expect(r.items.map(\.name) == ["good"])
        #expect(r.issues.count == 3)
        #expect(!runner.calls.contains { $0.line.contains("$(x)") || $0.line.contains("rm -rf") })
    }

    @Test func refreshRunsBrewUpdateFirst() async throws {
        let (runner, _) = try brewStub(existingApps: [])
        let checker = SourceChecker(runner: runner, homeDirectory: home, fileExists: { _ in true }, refreshHomebrewIndex: true)
        _ = await checker.check(.homebrew)
        #expect(runner.calls.first?.arguments == ["update"])
        #expect(runner.calls.dropFirst().first?.arguments == ["outdated", "--json=v2"])
    }

    @Test func brewMissingMeansToolMissing() async {
        let checker = SourceChecker(runner: StubRunner { _ in CommandResult(exitCode: 127, notFound: true) }, refreshHomebrewIndex: false)
        #expect(await checker.check(.homebrew).status == .toolMissing)
    }

    @Test func outdatedFailureIsSourceError() async {
        let checker = SourceChecker(runner: StubRunner { _ in CommandResult(exitCode: 1, stderr: "Error: boom") }, refreshHomebrewIndex: false)
        guard case .failed(let msg) = await checker.check(.homebrew).status else { Issue.record("expected failure"); return }
        #expect(msg.contains("boom"))
    }
}

@Suite("Other source checks")
struct OtherChecksTests {
    private func checker(_ h: @escaping @Sendable (Call) -> CommandResult) -> (StubRunner, SourceChecker) {
        let r = StubRunner(h)
        return (r, SourceChecker(runner: r, refreshHomebrewIndex: false))
    }

    /// Task 14: the subtitle "Checking npm… · 1 of 2" comes from `started`, so it must fire once per target, in order,
    /// before that target's commands run.
    @Test func checkAllAnnouncesEachTargetBeforeItsCommands() async {
        final class Seen: @unchecked Sendable {
            let lock = NSLock(); var events: [(CheckTarget, Int)] = []
            func add(_ t: CheckTarget, _ calls: Int) { lock.withLock { events.append((t, calls)) } }
        }
        let seen = Seen()
        let (runner, c) = checker { _ in CommandResult(exitCode: 0, stdout: "{}") }
        let results = await c.checkAll([.npm, .pnpm]) { t in seen.add(t, runner.calls.count) }
        #expect(results.map(\.target) == [.npm, .pnpm])
        #expect(seen.events.map(\.0) == [.npm, .pnpm])
        #expect(seen.events.first?.1 == 0, "npm announced before any command")
        #expect(seen.events.last?.1 == runner.calls.filter { $0.executable == "npm" }.count, "pnpm announced after npm's commands, before its own")
        #expect(runner.calls.contains { $0.executable == "pnpm" })
    }

    @Test func npmExitOneIsNormal() async throws {
        let json = try Fixture.text("npm-outdated.json")
        let (runner, c) = checker { _ in CommandResult(exitCode: 1, stdout: json) }
        let r = await c.check(.npm)
        #expect(r.status == .ok && r.items.count > 0)
        #expect(runner.calls[0].arguments == ["outdated", "-g", "--json"])
    }

    @Test func npmHostilePackageNameBecomesIssue() async {
        let json = #"{"evil;name":{"current":"1.0.0","latest":"1.1.0"},"good":{"current":"1.0.0","latest":"1.1.0"},"badver":{"current":"1.0.0","latest":"1.1.0;x"}}"#
        let (_, c) = checker { _ in CommandResult(exitCode: 1, stdout: json) }
        let r = await Task { await c.check(.npm) }.value
        #expect(r.items.map(\.name) == ["good"])
        #expect(Set(r.issues.map(\.subject)) == ["evil;name", "badver"])
    }

    @Test func npmCrashExitCodeIsFailure() async {
        let (_, c) = checker { _ in CommandResult(exitCode: 2, stderr: "ENOENT") }
        guard case .failed = await c.check(.npm).status else { Issue.record("expected failure"); return }
    }

    @Test func pnpmArgv() async throws {
        let json = try Fixture.text("pnpm-outdated.json")
        let (runner, c) = checker { _ in CommandResult(exitCode: 1, stdout: json) }
        let r = await c.check(.pnpm)
        #expect(runner.calls[0].arguments == ["outdated", "-g", "--format", "json"])
        #expect(r.items.count == 1 && r.items[0].notifyOnly == .major)
    }

    @Test func rustupExit100IsNormal() async throws {
        let text = try Fixture.text("rustup-check.txt")
        let (runner, c) = checker { _ in CommandResult(exitCode: 100, stdout: text) }
        let r = await c.check(.rustup)
        #expect(r.items.count == 2 && runner.calls[0].arguments == ["check"])
    }

    @Test func uvListPlusPyPI() async throws {
        let list = try Fixture.text("uv-tool-list.txt")
        let pypi = try Fixture.text("pypi-nano-pdf.json")
        let newer = #"{"info":{"name":"kimi-cli","version":"1.30.0"}}"#
        let (runner, c) = checker { call in
            if call.executable == "uv" { return ok(list) }
            if call.arguments.last == "https://pypi.org/pypi/nano-pdf/json" { return ok(pypi) }
            if call.arguments.last == "https://pypi.org/pypi/kimi-cli/json" { return ok(newer) }
            return CommandResult(exitCode: 22, stderr: "404")
        }
        let r = await c.check(.uv)
        #expect(r.items.map(\.name) == ["kimi-cli"])
        #expect(r.items[0].currentVersion == "1.12.0" && r.items[0].latestVersion == "1.30.0")
        #expect(runner.calls[0].arguments == ["tool", "list"])
        #expect(runner.calls.dropFirst().allSatisfy { $0.executable == "curl" })
    }

    @Test func uvPyPIFailureIsIssueOnly() async throws {
        let list = try Fixture.text("uv-tool-list.txt")
        let (_, c) = checker { call in call.executable == "uv" ? ok(list) : CommandResult(exitCode: 6, stderr: "Could not resolve host") }
        let r = await c.check(.uv)
        #expect(r.status == .ok && r.items.isEmpty && r.issues.count == 2)
    }

    @Test func masFixtureAndMissing() async throws {
        let text = try Fixture.text("mas-outdated.jsonl")
        let (runner, c) = checker { _ in ok(text, stderr: "Spotlight warning") }
        let r = await c.check(.appStore)
        #expect(r.items.count == 1 && runner.calls[0].arguments == ["outdated", "--json"])
        let (_, missing) = checker { _ in CommandResult(exitCode: 127, notFound: true) }
        #expect(await missing.check(.appStore).status == .toolMissing)
    }

    @Test func masRejectsNonNumericAdamID() async {
        let text = #"{"adamID":"12;ls","name":"X","version":"1","newVersion":"2"}"#
        let (_, c) = checker { _ in ok(text) }
        let r = await c.check(.appStore)
        #expect(r.items.isEmpty && r.issues.count == 1)
    }

    @Test func softwareUpdateFixture() async throws {
        let text = try Fixture.text("softwareupdate-list.txt")
        let (runner, c) = checker { _ in ok("", stderr: text) }
        let r = await c.check(.macOS)
        #expect(r.items.count == 3 && r.items.allSatisfy { $0.notifyOnly == .macOS })
        #expect(runner.calls[0].executable == "/usr/sbin/softwareupdate" && runner.calls[0].arguments == ["-l"])
    }

    @Test func oneFailingSourceDoesNotHideOthers() async throws {
        let rust = try Fixture.text("rustup-check.txt")
        let (_, c) = checker { call in
            switch call.executable {
            case "npm": return CommandResult(exitCode: -1, timedOut: true)
            case "rustup": return CommandResult(exitCode: 100, stdout: rust)
            default: return CommandResult(exitCode: 127, notFound: true)
            }
        }
        let results = await c.checkAll([.npm, .rustup, .appStore])
        #expect(results.map(\.target) == [.npm, .rustup, .appStore])
        guard case .failed(let msg) = results[0].status else { Issue.record("npm should fail"); return }
        #expect(msg.contains("timed out"))
        #expect(results[1].status == .ok && results[1].items.count == 2)
        #expect(results[2].status == .toolMissing)
    }
}
