import Foundation
import Testing
@testable import BumpbarCore

@Suite("Major policy")
struct VersionPolicyTests {
    @Test(arguments: [
        ("11.20.0", "12.2.3", true),
        ("9.11.0", "12.23.0", true),
        ("0.0.64", "0.0.86", false),
        ("1.0.70", "1.0.116", false),
        ("1.2.3", "1.2.3", false),
        ("2.0.0", "1.9.0", false),
        ("v1.2.0", "v2.0.0", true),
        ("1.7.1_2", "1.7.1_3", false),
        ("abc", "2.0.0", false),
        ("1.0.0", "latest", false),
        ("", "", false),
    ])
    func majorBump(current: String, latest: String, expected: Bool) {
        #expect(VersionPolicy.isMajorBump(from: current, to: latest) == expected)
    }

    @Test(arguments: [
        ("1.0.0", "1.0.1", true), ("1.0.1", "1.0.0", false), ("1.0", "1.0.0", false),
        ("0.9", "0.10", true), ("1.0.0", "1.0.0", false), ("x", "y", true),
    ])
    func updateAvailable(current: String, latest: String, expected: Bool) {
        #expect(VersionPolicy.isUpdateAvailable(current: current, latest: latest) == expected)
    }
}

@Suite("Name allowlist")
struct NameValidatorTests {
    @Test(arguments: [
        "git", "node@22", "@github/copilot", "@playwright/mcp", "kimi-cli", "nano_pdf", "a.b+c", "zerotier-one", "python@3.13",
    ])
    func accepts(_ name: String) {
        #expect(NameValidator.isValidPackageName(name))
    }

    @Test(arguments: [
        ";rm -rf ~", "$(x)", "`id`", "foo bar", " ", "", "-rf", "--force", "-", "foo\n", "foo\nbar", "a;b", "a|b", "a&b",
        "a>b", "a'b", "a\"b", "a\\b", "ünï", "a\tb", "a*b", "a$b", "~", "a\u{0}b",
    ])
    func rejects(_ name: String) {
        #expect(!NameValidator.isValidPackageName(name))
    }

    @Test func adamID() {
        #expect(NameValidator.isValidAdamID("1356178125"))
        #expect(!NameValidator.isValidAdamID(""))
        #expect(!NameValidator.isValidAdamID("12a"))
        #expect(!NameValidator.isValidAdamID("-1"))
        #expect(!NameValidator.isValidAdamID("123\n"))
        #expect(!NameValidator.isValidAdamID("١٢٣"))
    }

    @Test func versions() {
        #expect(NameValidator.isValidVersion("1.0.116"))
        #expect(NameValidator.isValidVersion("2.0.0-beta.1+build"))
        #expect(!NameValidator.isValidVersion("1.0@x"))
        #expect(!NameValidator.isValidVersion("1/2"))
        #expect(!NameValidator.isValidVersion("-1"))
        #expect(!NameValidator.isValidVersion("1 2"))
    }
}

@Suite("Run planning")
struct RunPlannerTests {
    @Test func updateAllExcludesNotifyOnly() {
        let items = [
            makeItem(.npm, "a", notify: .major),
            makeItem(.macOS, "m", notify: .macOS),
            makeItem(.npm, "b"),
            makeItem(.pnpm, "c", notify: .major),
        ]
        #expect(RunPlanner.updateAll(items).map(\.name) == ["b"])
    }

    @Test func safeInGroupOrderThenPasswordLast() {
        let items = [
            makeItem(.uv, "uvtool"),
            makeItem(.pnpm, "pn"),
            makeItem(.homebrewCask, "pkgcask", password: true),
            makeItem(.npm, "np"),
            makeItem(.appStore, "123", password: true),
            makeItem(.rustup, "stable-aarch64-apple-darwin"),
            makeItem(.homebrewFormula, "gh"),
            makeItem(.homebrewCask, "appcask"),
            makeItem(.homebrewFormula, "git"),
        ]
        let order = RunPlanner.updateAll(items).map(\.name)
        // Hard properties, independent of in-group input order:
        let firstPassword = order.firstIndex(of: "pkgcask")!
        #expect(order[firstPassword...] == ["pkgcask", "123"])
        let safe = Array(order[..<firstPassword])
        #expect(safe == ["gh", "appcask", "git", "np", "pn", "uvtool", "stable-aarch64-apple-darwin"])
    }

    @Test func ordersAreStableAcrossGroupsOfInput() {
        let items = [makeItem(.pnpm, "p"), makeItem(.npm, "n"), makeItem(.homebrewFormula, "h"), makeItem(.appStore, "1", password: true)]
        #expect(RunPlanner.ordered(items).map(\.name) == ["h", "n", "p", "1"])
    }
}
