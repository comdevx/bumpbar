import Foundation
import Testing
@testable import BumpbarCore

@Suite("npm / pnpm parser")
struct NpmParserTests {
    @Test func npmFixture() throws {
        let items = try NpmParser.parse(Fixture.text("npm-outdated.json"), source: .npm)
        #expect(items.count >= 5)
        #expect(items.allSatisfy { $0.source == .npm })
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })
        let mcp = try #require(byName["@playwright/mcp"])
        #expect(mcp.currentVersion == "0.0.64" && mcp.latestVersion == "0.0.86" && mcp.notifyOnly == nil)
        let copilot = try #require(byName["@github/copilot"])
        #expect(copilot.notifyOnly == nil)
        let nest = try #require(byName["@nestjs/cli"])
        #expect(nest.notifyOnly == .major)
        #expect(RunPlanner.updateAll(items).allSatisfy { $0.notifyOnly == nil })
        #expect(!RunPlanner.updateAll(items).contains { $0.name == "@nestjs/cli" })
    }

    @Test func usesLatestNotWanted() throws {
        let json = #"{"left-pad":{"current":"1.0.0","wanted":"1.1.0","latest":"1.3.0","dependent":"global"}}"#
        let items = try NpmParser.parse(json, source: .npm)
        #expect(items.map(\.latestVersion) == ["1.3.0"])
    }

    @Test func pnpmFixtureIsMajor() throws {
        let items = try NpmParser.parse(Fixture.text("pnpm-outdated.json"), source: .pnpm)
        #expect(items.count == 1)
        #expect(items[0].name == "pnpm" && items[0].currentVersion == "9.11.0" && items[0].latestVersion == "12.23.0")
        #expect(items[0].notifyOnly == .major)
        #expect(items[0].source == .pnpm)
    }

    @Test func emptyOutputMeansUpToDate() throws {
        #expect(try NpmParser.parse("", source: .npm).isEmpty)
        #expect(try NpmParser.parse("{}", source: .pnpm).isEmpty)
    }

    @Test func garbageThrows() {
        #expect(throws: ParseError.self) { try NpmParser.parse("npm ERR! boom", source: .npm) }
    }

    @Test func entriesWithoutCurrentAreSkipped() throws {
        let json = #"{"x":{"wanted":"1.0.0","latest":"2.0.0"},"y":{"current":"1.0.0","latest":"1.0.0"}}"#
        #expect(try NpmParser.parse(json, source: .npm).isEmpty)
    }
}

@Suite("rustup parser")
struct RustupParserTests {
    @Test func fixture() throws {
        let items = RustupParser.parse(try Fixture.text("rustup-check.txt"))
        #expect(items.count == 2)
        #expect(items[0].name == "stable-aarch64-apple-darwin")
        #expect(items[0].currentVersion == "1.94.0" && items[0].latestVersion == "1.100.0")
        #expect(items[1].name == "rustup")
        #expect(items[1].currentVersion == "1.29.0" && items[1].latestVersion == "1.29.3")
        #expect(items.allSatisfy { $0.source == .rustup && !$0.needsPassword && $0.notifyOnly == nil })
    }

    @Test func upToDateProducesNothing() {
        let text = """
        stable-aarch64-apple-darwin - Up to date : 1.100.0 (0ef1bc386 2026-11-09)
        rustup - Up to date : 1.29.3
        """
        #expect(RustupParser.parse(text).isEmpty)
    }

    @Test func capitalisedUpdateAvailable() {
        let items = RustupParser.parse("rustup - Update available : 1.29.0 -> 1.29.3")
        #expect(items.count == 1 && items[0].latestVersion == "1.29.3")
    }

    @Test func mixedLines() {
        let text = """
        stable-aarch64-apple-darwin - Up to date : 1.100.0 (x 2026-11-09)
        nightly-aarch64-apple-darwin - Update available : 1.101.0-nightly (a 2026-11-01) -> 1.102.0-nightly (b 2026-11-20)
        rustup - Up to date : 1.29.3
        """
        let items = RustupParser.parse(text)
        #expect(items.map(\.name) == ["nightly-aarch64-apple-darwin"])
        #expect(items[0].latestVersion == "1.102.0-nightly")
    }
}

@Suite("uv parser")
struct UvParserTests {
    @Test func listFixture() throws {
        let tools = UvParser.parseList(try Fixture.text("uv-tool-list.txt"))
        #expect(tools == [.init(name: "kimi-cli", version: "1.12.0"), .init(name: "nano-pdf", version: "0.2.1")])
    }

    @Test func listIgnoresNoise() {
        #expect(UvParser.parseList("No tools installed\n").isEmpty)
        #expect(UvParser.parseList("warning: something v1\n- exe\n").map(\.name) == [])
    }

    @Test func pypiLatest() throws {
        #expect(try UvParser.parsePyPILatest(Fixture.text("pypi-nano-pdf.json")) == "0.2.1")
        #expect(throws: ParseError.self) { try UvParser.parsePyPILatest("{}") }
        #expect(throws: ParseError.self) { try UvParser.parsePyPILatest("<html>") }
    }
}

@Suite("mas parser")
struct MasParserTests {
    @Test func jsonLinesFixture() throws {
        let items = try MasParser.parse(Fixture.text("mas-outdated.jsonl"))
        #expect(items.count == 1)
        #expect(items[0].name == "1356178125" && items[0].displayName == "Outline")
        #expect(items[0].currentVersion == "1.22.3" && items[0].latestVersion == "1.23.0")
        #expect(items[0].needsPassword && items[0].source == .appStore && items[0].notifyOnly == nil)
    }

    @Test func multipleLinesAndNoise() throws {
        let text = """
        Warning: Spotlight is still indexing
        {"adamID":1,"name":"A","version":"1","newVersion":"2"}

        {"adamID":"2","name":"B","version":"3","newVersion":"4"}
        """
        let items = try MasParser.parse(text)
        #expect(items.map(\.name) == ["1", "2"])
    }

    @Test func emptyAndMalformed() throws {
        #expect(try MasParser.parse("").isEmpty)
        #expect(throws: ParseError.self) { try MasParser.parse("{not json}") }
    }

    @Test func arrayForm() throws {
        #expect(try MasParser.parse(#"[{"adamID":5,"name":"X","version":"1","newVersion":"2"}]"#).count == 1)
    }
}

@Suite("softwareupdate parser")
struct SoftwareUpdateParserTests {
    @Test func fixture() throws {
        let items = SoftwareUpdateParser.parse(try Fixture.text("softwareupdate-list.txt"))
        #expect(items.count == 3)
        #expect(items.allSatisfy { $0.notifyOnly == .macOS && $0.source == .macOS && !$0.needsPassword })
        let safari = items[0]
        #expect(safari.displayName == "Safari" && safari.latestVersion == "27.2" && !safari.restartRequired)
        #expect(items[1].displayName == "macOS Tahoe 26.7.3" && items[1].restartRequired)
        #expect(items[2].latestVersion == "27.2.1" && items[2].restartRequired)
        #expect(items[1].name == "macOS Tahoe 26.7.3-25G342")
        #expect(RunPlanner.updateAll(items).isEmpty)
    }

    @Test func noUpdates() {
        #expect(SoftwareUpdateParser.parse("Software Update Tool\n\nFinding available software\nNo new software available.\n").isEmpty)
    }

    @Test func handWrittenRestartSample() {
        let text = "* Label: macOS Tahoe 26.7.3-25H123\n\tTitle: macOS Tahoe 26.7.3, Version: 26.7.3, Size: 7123456KiB, Recommended: YES, Action: restart,\n"
        let items = SoftwareUpdateParser.parse(text)
        #expect(items.count == 1 && items[0].restartRequired && items[0].notifyOnly == .macOS)
    }
}

@Suite("Homebrew parser")
struct HomebrewParserTests {
    @Test func outdatedFixture() throws {
        let list = try HomebrewParser.parseOutdated(Fixture.text("brew-outdated.json"))
        #expect(list.filter { !$0.isCask }.count == 7)
        #expect(list.filter(\.isCask).map(\.name) == ["anydesk", "jupyterlab-app", "neohtop", "tiled"])
        let gh = try #require(list.first { $0.name == "gh" })
        #expect(gh.currentVersion == "2.105.0" && gh.latestVersion == "2.106.0")
    }

    @Test func pinnedFormulaSkipped() throws {
        let json = #"{"formulae":[{"name":"x","installed_versions":["1"],"current_version":"2","pinned":true}],"casks":[]}"#
        #expect(try HomebrewParser.parseOutdated(json).isEmpty)
    }

    @Test(arguments: [
        ("zerotier-one", true), ("xquartz", true), ("microsoft-auto-update", true),
        ("adobe-creative-cloud", true), ("aladin", false), ("neohtop", false), ("tiled", false), ("jupyterlab-app", false),
    ])
    func needsPassword(token: String, expected: Bool) throws {
        let info = try HomebrewParser.parseCaskInfo(Fixture.text("cask-\(token).json"))
        #expect(info.token == token)
        #expect(info.needsPassword == expected)
    }

    @Test func appNames() throws {
        #expect(try HomebrewParser.parseCaskInfo(Fixture.text("cask-neohtop.json")).appNames == ["NeoHtop.app"])
        #expect(try HomebrewParser.parseCaskInfo(Fixture.text("cask-zerotier-one.json")).appNames.isEmpty)
    }

    @Test func installerWithoutSudoIsSafe() throws {
        // aladin: installer script without sudo
        #expect(try Fixture.text("cask-aladin.json").contains("\"installer\""))
        #expect(try !HomebrewParser.parseCaskInfo(Fixture.text("cask-aladin.json")).needsPassword)
    }

    @Test func garbage() {
        #expect(throws: ParseError.self) { try HomebrewParser.parseCaskInfo("Error: nope") }
        #expect(throws: ParseError.self) { try HomebrewParser.parseOutdated("") }
    }
}
