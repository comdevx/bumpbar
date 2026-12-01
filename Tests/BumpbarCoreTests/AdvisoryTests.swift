import Foundation
import Testing
@testable import BumpbarCore

// MARK: - Helpers

/// Stub transport: answers by a closure (throw to simulate a failure) and records every endpoint.
final class StubAdvisoryFetcher: AdvisoryFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [AdvisoryEndpoint] = []
    var handler: @Sendable (AdvisoryEndpoint) throws -> Data
    init(_ handler: @escaping @Sendable (AdvisoryEndpoint) throws -> Data) { self.handler = handler }
    var calls: [AdvisoryEndpoint] { lock.withLock { _calls } }
    func fetch(_ endpoint: AdvisoryEndpoint) async throws -> Data {
        lock.withLock { _calls.append(endpoint) }
        return try handler(endpoint)
    }
}

func fixtureData(_ name: String) throws -> Data { Data(try Fixture.text(name).utf8) }

func advisory(_ id: String, _ severity: AdvisorySeverity = .high, _ summary: String = "summary", extra: [String] = []) -> SecurityAdvisory {
    SecurityAdvisory(ids: [id] + extra, severity: severity, summary: summary)!
}

func npmItem(_ name: String, _ current: String? = "1.0.0", _ latest: String = "2.0.0", source: UpdateSource = .npm) -> UpdateItem {
    UpdateItem(source: source, name: name, currentVersion: current, latestVersion: latest)
}

func okResult(_ target: CheckTarget, _ items: [UpdateItem]) -> SourceResult { SourceResult(target: target, items: items) }

// MARK: - Ranges

@Suite("npm range matching")
struct NpmRangeTests {
    @Test(arguments: [
        ("<2.0.0", "1.9.9", true), ("<2.0.0", "2.0.0", false), ("<2.0.0", "2.0.1", false),
        (">=4.0.0 <4.17.21", "4.17.20", true), (">=4.0.0 <4.17.21", "4.17.21", false), (">=4.0.0 <4.17.21", "3.9.9", false),
        (">=4.0.0 <4.17.21", "4.0.0", true),
        ("<=4.17.23", "4.17.23", true), ("<=4.17.23", "4.17.24", false),
        ("<1.0.0 || >=2.0.0 <2.1.0", "0.5.0", true), ("<1.0.0 || >=2.0.0 <2.1.0", "1.5.0", false),
        ("<1.0.0 || >=2.0.0 <2.1.0", "2.0.5", true), ("<1.0.0 || >=2.0.0 <2.1.0", "2.1.0", false),
        ("*", "9.9.9", true), (">= 1.0.0", "1.0.0", true), ("<2", "1.9.0", true), ("<2", "2.0.0", false),
        ("<1.0.0", "1.0.0-rc.1", true), ("<1.0.0", "1.0.0", false), (">1.0.0-alpha", "1.0.0-beta", true),
        ("<1.0.0-beta.2", "1.0.0-beta.10", false), ("<1.0.0-beta.10", "1.0.0-beta.2", true),
        ("=1.2.3", "1.2.3", true), ("1.2.3", "1.2.4", false), ("<2.0.0", "v1.0.0", true),
    ])
    func table(_ range: String, _ version: String, _ expected: Bool) {
        #expect(AdvisoryPolicy.npmRangeContains(range, version: version) == expected, "\(range) contains \(version)")
    }

    @Test(arguments: ["", "   ", "garbage", "<", ">=a.b.c", "1.0.0 - 2.0.0", "^1.2.3 hello", "<1.0.0 ||", "|| <1.0.0", "<1.0.0.0", "<1..0"])
    func garbageRangeIsNil(_ range: String) {
        #expect(AdvisoryPolicy.npmRangeContains(range, version: "1.0.0") == nil, "\(range)")
    }

    @Test(arguments: ["", "x.y.z", "1.0.0.0", "-1.0.0", "1.0.0-"])
    func garbageVersionIsNil(_ v: String) { #expect(AdvisoryPolicy.npmRangeContains("<2.0.0", version: v) == nil) }

    @Test func hugeRangeDoesNotCrash() {
        #expect(AdvisoryPolicy.npmRangeContains(String(repeating: "<1.0.0 || ", count: 400) + "<2.0.0", version: "1.0.0") == nil)
    }
}

@Suite("PEP 440 comparison")
struct Pep440Tests {
    @Test(arguments: [
        ("< 2.20.0", "2.19.0", true), ("< 2.20.0", "2.20.0", false), ("< 2.20.0", "2.20.0rc1", true),
        (">= 2.3.0, < 2.31.0", "2.3.0", true), (">= 2.3.0, < 2.31.0", "2.2.9", false), (">= 2.3.0, < 2.31.0", "2.31.0", false),
        (">= 2.3.0, < 2.31.0", "2.30.9", true),
        ("<= 2.19.1", "2.19.1", true), ("<= 2.19.1", "2.19.2", false), ("<= 2.19.1", "2.19.1.post1", false),
        ("< 1.0", "1.0.0", false), ("< 1.0", "0.9.9.9", true), ("= 1.0", "1.0.0", true), ("== 1.0", "1.0.1", false),
        ("< 1.0", "1.0.dev1", true), ("< 1.0", "1.0a1", true), ("< 1.0b1", "1.0a9", true), ("< 1.0rc1", "1.0b9", true),
        ("> 1.0", "1.0.post1", true), ("> 1.0.post1", "1.0", false), ("< 2.0", "1!0.5", false), ("!= 1.1", "1.1", false),
        ("< 1.0", "v0.9", true), ("< 1.0", "0.9-1", true), ("< 1.0", "1.0-1", false), ("< 1.0", "1.0+local", false),
    ])
    func table(_ range: String, _ version: String, _ expected: Bool) {
        #expect(AdvisoryPolicy.pypiRangeContains(range, version: version) == expected, "\(range) contains \(version)")
    }

    @Test(arguments: ["", ">=", "<2.0 ||", "~=1.0", "== 1.0.*", "< x.y", "< 1.0, garbage"])
    func garbageRangeIsNil(_ range: String) { #expect(AdvisoryPolicy.pypiRangeContains(range, version: "1.0") == nil, "\(range)") }

    @Test(arguments: ["", "abc", "1.0.0.", "1..0", "1.0 beta wolf"])
    func garbageVersionIsNil(_ v: String) { #expect(AdvisoryPolicy.pypiRangeContains("< 2.0", version: v) == nil, "\(v)") }

    @Test func orderingOfSpellings() throws {
        let order = ["1.0.dev1", "1.0a1.dev1", "1.0a1", "1.0b1", "1.0rc1", "1.0", "1.0.post1.dev1", "1.0.post1", "1.0.1", "2!0.1"]
        let versions = try order.map { try #require(PEP440Version($0), "\($0)") }
        for i in 0..<(versions.count - 1) { #expect(versions[i] < versions[i + 1], "\(order[i]) < \(order[i + 1])") }
        #expect(PEP440Version("1.0")! == PEP440Version("1.0.0")!)
        #expect(PEP440Version("1.0-alpha2")! == PEP440Version("1.0a2")!)
    }

    @Test(arguments: [
        (["2.20.0"], "2.19.0", "2.20.0", true), (["2.20.0"], "2.19.0", "2.19.5", false), (["2.20.0"], "2.19.0", "3.0", true),
        (["1.2.5", "2.0.1"], "1.3.0", "1.3.5", false), (["1.2.5", "2.0.1"], "1.3.0", "2.0.1", true),
        ([], "1.0", "9.0", false), (["junk"], "1.0", "9.0", false),
    ])
    func fixedInTable(_ fixed: [String], _ installed: String, _ offered: String, _ expected: Bool) {
        #expect(AdvisoryPolicy.pypiFixedEarnsBadge(fixedIn: fixed, installed: installed, offered: offered, severity: .high) == expected)
    }
}

// MARK: - Badge rule

@Suite("Badge rule")
struct BadgeRuleTests {
    @Test func allConditionsHold() {
        #expect(AdvisoryPolicy.earnsBadge(installedVulnerable: true, offeredVulnerable: false, severity: .high, withdrawn: false))
        #expect(AdvisoryPolicy.earnsBadge(installedVulnerable: true, offeredVulnerable: false, severity: .critical, withdrawn: false))
    }
    @Test func installedNotVulnerableFlips() {
        #expect(!AdvisoryPolicy.earnsBadge(installedVulnerable: false, offeredVulnerable: false, severity: .high, withdrawn: false))
    }
    @Test func offeredStillVulnerableFlips() {
        #expect(!AdvisoryPolicy.earnsBadge(installedVulnerable: true, offeredVulnerable: true, severity: .critical, withdrawn: false))
    }
    @Test(arguments: [AdvisorySeverity.low, .moderate]) func lowSeveritiesFlip(_ s: AdvisorySeverity) {
        #expect(!AdvisoryPolicy.earnsBadge(installedVulnerable: true, offeredVulnerable: false, severity: s, withdrawn: false))
    }
    @Test func unknownSeverityFlips() {
        #expect(!AdvisoryPolicy.earnsBadge(installedVulnerable: true, offeredVulnerable: false, severity: nil, withdrawn: false))
    }
    @Test func withdrawnFlips() {
        #expect(!AdvisoryPolicy.earnsBadge(installedVulnerable: true, offeredVulnerable: false, severity: .critical, withdrawn: true))
    }
    @Test func npmRangeEndToEnd() {
        #expect(AdvisoryPolicy.npmEarnsBadge(range: "<2.0.0", installed: "1.0.0", offered: "2.0.0", severity: .high))
        #expect(!AdvisoryPolicy.npmEarnsBadge(range: "<2.0.0", installed: "2.0.0", offered: "3.0.0", severity: .high), "installed already safe")
        #expect(!AdvisoryPolicy.npmEarnsBadge(range: "<2.0.0", installed: "1.0.0", offered: "1.5.0", severity: .high), "offered still vulnerable")
        #expect(!AdvisoryPolicy.npmEarnsBadge(range: "garbage", installed: "1.0.0", offered: "2.0.0", severity: .high), "garbage range: no badge")
        #expect(!AdvisoryPolicy.npmEarnsBadge(range: "*", installed: "1.0.0", offered: "2.0.0", severity: .high), "everything vulnerable")
    }
    @Test func pypiMultipleRanges() {
        #expect(AdvisoryPolicy.pypiEarnsBadge(ranges: ["< 1.0", ">= 2.0, < 2.5"], installed: "2.1", offered: "3.0", severity: .high))
        #expect(!AdvisoryPolicy.pypiEarnsBadge(ranges: ["< 1.0", ">= 2.0, < 2.5"], installed: "2.1", offered: "0.5", severity: .high))
        #expect(!AdvisoryPolicy.pypiEarnsBadge(ranges: ["junk"], installed: "2.1", offered: "3.0", severity: .high))
    }
}

@Suite("Severity mapping")
struct SeverityTests {
    @Test(arguments: [("low", AdvisorySeverity.low), ("moderate", .moderate), ("medium", .moderate), ("MEDIUM", .moderate),
                      ("high", .high), ("HIGH", .high), ("critical", .critical), ("CRITICAL", .critical)])
    func maps(_ raw: String, _ expected: AdvisorySeverity) { #expect(AdvisorySeverity.parse(raw) == expected) }
    @Test(arguments: ["", "info", "none", "unknown", "severe", "<script>"]) func unknownIsNil(_ raw: String) { #expect(AdvisorySeverity.parse(raw) == nil) }
    @Test func nilIsNil() { #expect(AdvisorySeverity.parse(nil) == nil) }
    @Test func orderAndBadge() {
        #expect(AdvisorySeverity.critical > .high && AdvisorySeverity.high > .moderate && AdvisorySeverity.moderate > .low)
        #expect(AdvisorySeverity.allCases.filter(\.earnsBadge) == [.high, .critical])
    }
}

// MARK: - Ids, links, sanitising

@Suite("Advisory ids and links")
struct AdvisoryIDTests {
    @Test func linksFromValidIds() {
        #expect(AdvisoryID.url(for: "GHSA-3fx5-fwvr-xrjg")?.absoluteString == "https://github.com/advisories/GHSA-3fx5-fwvr-xrjg")
        #expect(AdvisoryID.url(for: "CVE-2018-18074")?.absoluteString == "https://nvd.nist.gov/vuln/detail/CVE-2018-18074")
        #expect(AdvisoryID.url(for: "CVE-2026-1234567")?.absoluteString == "https://nvd.nist.gov/vuln/detail/CVE-2026-1234567")
        #expect(AdvisoryID.url(for: "PYSEC-2018-28")?.absoluteString == "https://osv.dev/vulnerability/PYSEC-2018-28")
        #expect(SecurityAdvisory.appleSecurityReleasesURL.absoluteString == "https://support.apple.com/en-us/100100")
    }

    @Test(arguments: [
        "", "GHSA", "GHSA-3fx5-fwvr", "GHSA-3fx5-fwvr-xrjg-aaaa", "GHSA-3FX5-FWVR-XRJG", "ghsa-3fx5-fwvr-xrjg", "GHSA-3fx5-fwvr-xrj1",
        "GHSA-3fx5-fwvr-xrjg ", " GHSA-3fx5-fwvr-xrjg", "GHSA-3fx5-fwvr-xrjg\n", "GHSA-3fx5-fwvr-xrjg/../evil", "GHSA-3fx5-fwvr-xrjg?x=1",
        "CVE-18-1234", "CVE-2018-123", "CVE-2018-", "cve-2018-18074", "CVE-2018-18074#x", "CVE-2018-18074/../x", "CVE-٢٠١٨-١٨٠٧٤",
        "PYSEC-2018", "PYSEC-2018-", "PYSEC-2018-x", "PYSEC-18-28", "javascript:alert(1)", "https://github.com/advisories/GHSA-3fx5-fwvr-xrjg",
        "GHSA-3fx5-fwvr-xrjg%0a", "GHSA-аbcd-fwvr-xrjg",
    ])
    func hostileOrOddIdsGetNoLink(_ id: String) {
        #expect(!AdvisoryID.isValid(id), "\(id.debugDescription)")
        #expect(AdvisoryID.url(for: id) == nil)
        #expect(SecurityAdvisory(ids: [id], severity: .high, summary: "x") == nil)
    }

    @Test func primaryIdPrefersCveThenGhsaThenPysec() {
        let all = ["PYSEC-2018-28", "GHSA-x84v-xcm2-53pg", "CVE-2018-18074"]
        #expect(SecurityAdvisory(ids: all, severity: .high, summary: "")!.id == "CVE-2018-18074")
        #expect(SecurityAdvisory(ids: Array(all.dropLast()), severity: .high, summary: "")!.id == "GHSA-x84v-xcm2-53pg")
        #expect(SecurityAdvisory(ids: ["PYSEC-2018-28"], severity: .high, summary: "")!.id == "PYSEC-2018-28")
        #expect(SecurityAdvisory(ids: all, severity: .high, summary: "")!.ids == ["CVE-2018-18074", "GHSA-x84v-xcm2-53pg", "PYSEC-2018-28"])
    }

    @Test func invalidIdsAreDroppedFromTheList() {
        let a = SecurityAdvisory(ids: ["bad", "GHSA-x84v-xcm2-53pg", "GHSA-x84v-xcm2-53pg"], severity: .high, summary: "")!
        #expect(a.ids == ["GHSA-x84v-xcm2-53pg"])
        #expect(a.url?.absoluteString == "https://github.com/advisories/GHSA-x84v-xcm2-53pg")
    }

    /// The npm payload carries a URL: only the id in it is used, never the URL.
    @Test(arguments: [
        ("https://github.com/advisories/GHSA-3fx5-fwvr-xrjg", "GHSA-3fx5-fwvr-xrjg"),
        ("https://github.com/advisories/GHSA-3fx5-fwvr-xrjg/", "GHSA-3fx5-fwvr-xrjg"),
    ])
    func idFromPayloadUrl(_ url: String, _ expected: String) { #expect(AdvisoryID.ghsa(fromURL: url) == expected) }

    @Test(arguments: [
        "javascript:alert(1)", "file:///etc/passwd", "http://github.com/advisories/GHSA-3fx5-fwvr-xrjg",
        "https://github.com.evil.io/advisories/GHSA-3fx5-fwvr-xrjg", "https://evil.io/GHSA-3fx5-fwvr-xrjg", "not a url", "",
        "https://github.com/advisories/GHSA-bad", "data:text/html,GHSA-3fx5-fwvr-xrjg",
    ])
    func hostilePayloadUrlsYieldNoId(_ url: String) { #expect(AdvisoryID.ghsa(fromURL: url) == nil, "\(url)") }

    @Test func linkIsAlwaysOnAFixedHost() {
        let hosts: Set<String> = ["github.com", "nvd.nist.gov", "osv.dev"]
        for id in ["GHSA-3fx5-fwvr-xrjg", "CVE-2018-18074", "PYSEC-2018-28"] {
            let url = AdvisoryID.url(for: id)!
            #expect(url.scheme == "https" && hosts.contains(url.host ?? ""))
        }
    }
}

@Suite("Advisory text and merging")
struct AdvisoryTextTests {
    @Test func stripsControlsAndCollapsesWhitespace() {
        #expect(SecurityAdvisory.sanitize("  a\u{0}b\u{7}  c\n\n\td\r\ne\u{1B}[31m ") == "ab c d e[31m")
        #expect(SecurityAdvisory.sanitize("evil\u{202E}txt\u{200B}x") == "eviltxtx", "bidi override and zero width removed")
        #expect(SecurityAdvisory.sanitize("") == "")
        #expect(SecurityAdvisory.sanitize("\n\t \u{0}") == "")
    }

    @Test func capsLength() {
        let long = String(repeating: "word ", count: 200)
        let s = SecurityAdvisory.sanitize(long)
        #expect(s.count <= SecurityAdvisory.summaryLimit)
        #expect(s.hasSuffix("…"))
        #expect(SecurityAdvisory.sanitize(String(repeating: "a", count: 300)) == String(repeating: "a", count: 300), "exactly the cap is kept unchanged, no ellipsis")
        #expect(SecurityAdvisory.sanitize(String(repeating: "a", count: 301)).count == 300)
    }

    @Test func markdownIsKeptAsPlainText() {
        let raw = "[click](https://evil.io) **bold** <a href=\"x\">y</a>"
        #expect(SecurityAdvisory.sanitize(raw) == raw, "not interpreted, not stripped: the UI shows it verbatim")
        #expect(advisory("CVE-2018-18074", .high, raw).summary == raw)
        #expect(advisory("CVE-2018-18074").url?.host == "nvd.nist.gov", "text never changes the link")
    }

    @Test func sameVulnerabilityUnderDifferentIdsCountsOnce() {
        let merged = SecurityAdvisory.deduplicated([
            advisory("GHSA-x84v-xcm2-53pg", .high, "from github"),
            advisory("PYSEC-2018-28", .critical, "from pypi", extra: ["CVE-2018-18074", "GHSA-x84v-xcm2-53pg"]),
            advisory("GHSA-j8r2-6x86-q33q", .high),
        ])
        #expect(merged.count == 2)
        let first = merged.first!
        #expect(first.severity == .high || first.severity == .critical)
        let bridged = merged.first { $0.ids.contains("PYSEC-2018-28") }!
        #expect(bridged.id == "CVE-2018-18074")
        #expect(bridged.ids.contains("GHSA-x84v-xcm2-53pg"), "ids united")
        #expect(bridged.severity == .critical, "highest severity kept")
    }

    @Test func aBridgingAdvisoryJoinsTwoEarlierOnes() {
        let merged = SecurityAdvisory.deduplicated([advisory("GHSA-x84v-xcm2-53pg"), advisory("PYSEC-2018-28"),
                                                    advisory("CVE-2018-18074", extra: ["GHSA-x84v-xcm2-53pg", "PYSEC-2018-28"])])
        #expect(merged.count == 1)
    }

    @Test func sortedBySeverityThenId() {
        let merged = SecurityAdvisory.deduplicated([advisory("CVE-2020-0002", .high), advisory("CVE-2020-0001", .high), advisory("CVE-2020-0003", .critical)])
        #expect(merged.map(\.id) == ["CVE-2020-0003", "CVE-2020-0001", "CVE-2020-0002"])
    }
}

// MARK: - Model persistence

@Suite("Advisory persistence")
struct AdvisoryPersistenceTests {
    /// A last-results.json written before D-014 (no advisory keys) still loads, with no advisories.
    @Test func oldLastResultsStillDecode() throws {
        let old = """
        {"checkedAt":"2026-11-30T09:00:00Z","results":[{"target":"npm","status":{"ok":{}},"issues":[],"items":[
        {"source":"npm","name":"next","displayName":"next","currentVersion":"13.1.2","latestVersion":"16.4.6","needsPassword":false,"restartRequired":false},
        {"source":"macOS","name":"Tahoe","displayName":"macOS Tahoe","latestVersion":"26.7.3","needsPassword":false,"notifyOnly":"macOS","restartRequired":true}]}]}
        """
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let stored = try dec.decode(StoredResults.self, from: Data(old.utf8))
        let items = stored.results[0].items
        #expect(items.count == 2)
        #expect(items.allSatisfy { $0.advisories.isEmpty && !$0.securityOnlyRelease && !$0.isSecurityFix })
        #expect(items[1].notifyOnly == .macOS && items[1].currentVersion == nil)
    }

    @Test func realOldFixtureFilesStillDecode() throws {
        // An item encoded by the pre-D-014 model: exactly its keys, nothing else.
        let json = #"{"currentVersion":"1.0.0","displayName":"x","latestVersion":"1.1.0","name":"x","needsPassword":false,"restartRequired":false,"source":"npm"}"#
        let item = try JSONDecoder().decode(UpdateItem.self, from: Data(json.utf8))
        #expect(item == UpdateItem(source: .npm, name: "x", currentVersion: "1.0.0", latestVersion: "1.1.0"))
    }

    @Test func advisoriesSurviveSaveAndLoad() throws {
        let dir = TestPaths.tempDir("adv")
        let item = npmItem("next", "13.1.2", "16.4.6").withAdvisories([advisory("GHSA-3fx5-fwvr-xrjg", .critical, "bad"), advisory("CVE-2018-18074", .high)])
        let mac = UpdateItem(source: .macOS, name: "label", currentVersion: nil, latestVersion: "26.6.1 (a)", notifyOnly: .macOS, securityOnlyRelease: true)
        let store = ResultsStore(directory: dir)
        store.save(StoredResults(checkedAt: Date(timeIntervalSince1970: 1_800_000_000), results: [okResult(.npm, [item]), okResult(.macOS, [mac])]))
        let loaded = try #require(store.load())
        #expect(loaded.results[0].items[0] == item)
        #expect(loaded.results[0].items[0].highestSeverity == .critical)
        #expect(loaded.results[1].items[0].securityOnlyRelease)
        #expect(loaded.results[1].items[0].isSecurityFix)
    }

    @Test func isSecurityFixAndHighestSeverity() {
        let plain = npmItem("a")
        #expect(plain.highestSeverity == nil && !plain.isSecurityFix)
        let one = plain.withAdvisories([advisory("CVE-2020-0001", .high)])
        #expect(one.highestSeverity == .high && one.isSecurityFix)
        #expect(plain.withAdvisories([advisory("CVE-2020-0001", .high), advisory("CVE-2020-0002", .critical)]).highestSeverity == .critical)
        #expect(!plain.withAdvisories([advisory("CVE-2020-0001", .moderate)]).isSecurityFix, "a stored low advisory never counts")
    }

    @Test func notifiedStoreRoundTrips() {
        let dir = TestPaths.tempDir("notified")
        let store = NotifiedAdvisoryStore(directory: dir)
        #expect(store.load().isEmpty)
        store.save(["GHSA-3fx5-fwvr-xrjg", "label"])
        #expect(NotifiedAdvisoryStore(directory: dir).load() == ["GHSA-3fx5-fwvr-xrjg", "label"])
        try? "garbage".write(to: store.fileURL, atomically: true, encoding: .utf8)
        #expect(store.load().isEmpty, "a corrupt file reads as empty")
    }
}

// MARK: - macOS detection

@Suite("macOS security-only detection")
struct MacOSSecurityOnlyTests {
    /// Constructed fixtures: no security-only release was pending on this Mac (plan, spike result).
    func parse(_ label: String, _ title: String, _ version: String) -> UpdateItem {
        SoftwareUpdateParser.parse("""
        Software Update found the following new or updated software:
        * Label: \(label)
        \tTitle: \(title), Version: \(version), Size: 120KiB, Recommended: YES, Action: restart,
        """).first!
    }

    @Test(arguments: [
        ("macOS26.6.1-a", "macOS Tahoe 26.6.1 (a)", "26.6.1 (a)"),
        ("RSR-13.4.1-c", "macOS Ventura 13.4.1 (c)", "13.4.1 (c)"),
        ("BSI-26.4", "Background Security Improvement 26.4", "26.4"),
        ("RSR-1", "Rapid Security Response", "13.3.1"),
        ("Rapid Security Response 13.3.1 (a)", "macOS Ventura", "13.3.1"),
        ("x", "macOS Tahoe 26.6.1 (b)", "26.6.1(b)"),
        ("x", "background security improvement for macOS", "26.4"),
        ("x", "macOS Tahoe 26.6.1 (a)", "26.6.1"),   // title fallback: plain Version, suffix only in the title
    ])
    func securityOnly(_ label: String, _ title: String, _ version: String) {
        #expect(parse(label, title, version).securityOnlyRelease, "\(label) | \(title) | \(version)")
    }

    @Test(arguments: [
        ("macOS Tahoe 26.7.3-25G342", "macOS Tahoe 26.7.3", "26.7.3"),
        ("macOS 27.2.1-26B131", "macOS 27.2.1", "27.2.1"),
        ("Safari27.2TahoeAuto-27.2", "Safari", "27.2"),
        ("Xcode", "Command Line Tools for Xcode 26.1", "26.1"),
        ("beta", "macOS Tahoe 26.7 beta (2)", "26.7 beta (2)"),
        ("x", "macOS Tahoe 26.7 (ab)", "26.7 (ab)"),
        ("x", "Security Update for something", "1.0"),
        ("x", "Rapid Security Resp", "13.3.1"),
    ])
    func regularReleasesAreNeverMarked(_ label: String, _ title: String, _ version: String) {
        #expect(!parse(label, title, version).securityOnlyRelease, "\(label) | \(title) | \(version)")
    }

    @Test func realFixtureHasNoSecurityOnlyItem() throws {
        let items = SoftwareUpdateParser.parse(try Fixture.text("softwareupdate-list.txt"))
        #expect(items.count == 3 && items.allSatisfy { !$0.securityOnlyRelease })
    }

    @Test func securityOnlyItemStaysNotifyOnlyAndIsASecurityFix() {
        let item = parse("macOS26.6.1-a", "macOS Tahoe 26.6.1 (a)", "26.6.1 (a)")
        #expect(item.notifyOnly == .macOS && item.isSecurityFix && item.advisories.isEmpty)
    }
}

// MARK: - Request building

@Suite("Advisory requests")
struct AdvisoryRequestTests {
    @Test func npmBulkRequest() throws {
        let r = try AdvisoryEndpoint.npmBulk(["ms": ["0.7.0"], "@scope/pkg": ["1.0.0"]]).request()
        #expect(r.httpMethod == "POST")
        #expect(r.url?.absoluteString == "https://registry.npmjs.org/-/npm/v1/security/advisories/bulk")
        let body = try #require(r.httpBody)
        #expect(try JSONSerialization.jsonObject(with: body) as? [String: [String]] == ["ms": ["0.7.0"], "@scope/pkg": ["1.0.0"]])
        #expect(r.value(forHTTPHeaderField: "User-Agent") == "Bumpbar")
    }

    @Test func githubRequest() throws {
        let r = try AdvisoryEndpoint.githubPip(name: "requests", version: "2.19.0").request()
        #expect(r.url?.absoluteString == "https://api.github.com/advisories?ecosystem=pip&affects=requests@2.19.0&per_page=100")
        #expect(r.httpMethod == "GET")
        #expect(r.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(r.value(forHTTPHeaderField: "User-Agent") == "Bumpbar")
        #expect(r.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(r.timeoutInterval <= 15)
    }

    @Test func pypiAndNvdRequests() throws {
        #expect(try AdvisoryEndpoint.pypiVersion(name: "requests", version: "2.19.0").request().url?.absoluteString == "https://pypi.org/pypi/requests/2.19.0/json")
        #expect(try AdvisoryEndpoint.pypiVersion(name: "a.b_c-d", version: "1.0+local").request().url?.absoluteString == "https://pypi.org/pypi/a.b_c-d/1.0%2Blocal/json")
        #expect(try AdvisoryEndpoint.nvd(cve: "CVE-2018-18074").request().url?.absoluteString == "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2018-18074")
    }

    @Test(arguments: [
        AdvisoryEndpoint.githubPip(name: "req uests", version: "1.0"), .githubPip(name: "../x", version: "1.0"), .githubPip(name: "a/b", version: "1.0"),
        .githubPip(name: "-x", version: "1.0"), .githubPip(name: "requests", version: "1.0&per_page=1"), .githubPip(name: "requests", version: "1 0"),
        .githubPip(name: "a@b", version: "1.0"), .githubPip(name: "requests", version: ""), .githubPip(name: "requests", version: "1.0\n"),
        .pypiVersion(name: "a/../../x", version: "1.0"), .pypiVersion(name: "requests", version: "../1.0"), .pypiVersion(name: "requests", version: "1.0?x=1"),
        .nvd(cve: "CVE-2018-18074&x=1"), .nvd(cve: "GHSA-3fx5-fwvr-xrjg"), .nvd(cve: ""),
        .npmBulk([:]), .npmBulk(["a b": ["1.0.0"]]), .npmBulk(["-x": ["1.0.0"]]), .npmBulk(["ok": []]), .npmBulk(["ok": ["1.0.0\""]]), .npmBulk(["ok": ["1.0/2"]]),
    ])
    func invalidInputNeverBuildsARequest(_ endpoint: AdvisoryEndpoint) {
        #expect(throws: AdvisoryFetchError.invalidInput) { try endpoint.request() }
    }
}

// MARK: - Parsers on recorded real payloads

@Suite("Advisory parsers (recorded payloads)")
struct AdvisoryParserTests {
    @Test func npmBulk() throws {
        let p = try #require(AdvisoryParsers.parseNpmBulk(try fixtureData("npm-advisories-bulk.json")))
        #expect(Set(p.keys) == ["ms", "lodash"])
        let ms = try #require(p["ms"])
        #expect(ms.count == 2)
        let high = try #require(ms.first { $0.ghsa == "GHSA-3fx5-fwvr-xrjg" })
        #expect(high.severity == .high && high.vulnerableVersions == "<0.7.1" && high.title.contains("ms"))
        #expect(p["lodash"]?.contains { $0.vulnerableVersions == ">=3.7.0 <4.17.19" } == true)
    }

    @Test func githubAdvisories() throws {
        let g = try #require(AdvisoryParsers.parseGitHub(try fixtureData("github-advisories-requests-2.19.0.json")))
        #expect(g.count == 5)
        let high = try #require(g.first { $0.ghsa == "GHSA-x84v-xcm2-53pg" })
        #expect(high.cve == "CVE-2018-18074" && high.severity == .high && !high.withdrawn)
        #expect(high.ranges.map(\.range) == ["<= 2.19.1"] && high.ranges.map(\.package) == ["requests"])
        #expect(g.filter { $0.severity == .moderate }.count == 4, "GitHub's medium maps to moderate")
    }

    @Test func pypiVulnerabilities() throws {
        let v = try #require(AdvisoryParsers.parsePyPI(try fixtureData("pypi-requests-2.19.0.json")))
        #expect(v.count == 10)
        let first = try #require(v.first { $0.ids.contains("PYSEC-2018-28") })
        #expect(Set(first.ids) == ["PYSEC-2018-28", "CVE-2018-18074", "GHSA-x84v-xcm2-53pg"])
        #expect(first.fixedIn == ["2.20.0"] && !first.withdrawn)
    }

    @Test func nvdSeverity() throws {
        #expect(AdvisoryParsers.parseNVDSeverity(try fixtureData("nvd-CVE-2018-18074.json")) == .high)
    }

    @Test func nvdPrefersTheNewestMetric() {
        let json = #"{"vulnerabilities":[{"cve":{"metrics":{"cvssMetricV30":[{"cvssData":{"baseSeverity":"LOW"}}],"cvssMetricV31":[{"cvssData":{"baseSeverity":"HIGH"}}],"cvssMetricV40":[{"cvssData":{"baseSeverity":"CRITICAL"}}]}}}]}"#
        #expect(AdvisoryParsers.parseNVDSeverity(Data(json.utf8)) == .critical)
        let v31 = #"{"vulnerabilities":[{"cve":{"metrics":{"cvssMetricV30":[{"cvssData":{"baseSeverity":"LOW"}}],"cvssMetricV31":[{"cvssData":{"baseSeverity":"HIGH"}}]}}}]}"#
        #expect(AdvisoryParsers.parseNVDSeverity(Data(v31.utf8)) == .high)
        #expect(AdvisoryParsers.parseNVDSeverity(Data(#"{"vulnerabilities":[]}"#.utf8)) == nil)
        #expect(AdvisoryParsers.parseNVDSeverity(Data(#"{"vulnerabilities":[{"cve":{"metrics":{"cvssMetricV2":[{"cvssData":{"baseSeverity":"HIGH"}}]}}}]}"#.utf8)) == nil, "v2 is not used")
    }

    @Test func garbageIsNilNotACrash() {
        for junk in ["", "null", "[]", "{", "<html>", #"{"a":1}"#] {
            _ = AdvisoryParsers.parseNpmBulk(Data(junk.utf8))
            _ = AdvisoryParsers.parseGitHub(Data(junk.utf8))
            _ = AdvisoryParsers.parsePyPI(Data(junk.utf8))
            _ = AdvisoryParsers.parseNVDSeverity(Data(junk.utf8))
        }
        #expect(AdvisoryParsers.parseNpmBulk(Data("{".utf8)) == nil)
        #expect(AdvisoryParsers.parseGitHub(Data(#"{"message":"rate limit"}"#.utf8)) == nil)
    }

    @Test func hostileIdsAndUrlsInPayloadsAreDropped() throws {
        let npm = #"{"pkg":[{"url":"https://github.com.evil.io/advisories/GHSA-3fx5-fwvr-xrjg","title":"t","severity":"high","vulnerable_versions":"<2.0.0"}]}"#
        let p = try #require(AdvisoryParsers.parseNpmBulk(Data(npm.utf8)))
        #expect(p["pkg"]?.first?.ghsa == nil)
        let gh = #"[{"ghsa_id":"javascript:alert(1)","cve_id":"CVE-1-2","severity":"high","summary":"s","html_url":"https://evil.io","vulnerabilities":[]}]"#
        let g = try #require(AdvisoryParsers.parseGitHub(Data(gh.utf8)))
        #expect(g.first?.ghsa == nil && g.first?.cve == nil)
        let py = #"{"vulnerabilities":[{"id":"x/../y","aliases":["CVE-2020-1234","<b>"],"fixed_in":["1.0"],"link":"https://evil.io"}]}"#
        #expect(AdvisoryParsers.parsePyPI(Data(py.utf8))?.first?.ids == ["CVE-2020-1234"])
    }

    @Test func perItemCapIsEnforced() throws {
        let list = (0..<400).map { #"{"url":"https://github.com/advisories/GHSA-3fx5-fwvr-xrjg","title":"t","severity":"high","vulnerable_versions":"<2.0.0"}"# + ($0 < 0 ? "" : "") }
        let json = #"{"pkg":["# + list.joined(separator: ",") + "]}"
        #expect(AdvisoryParsers.parseNpmBulk(Data(json.utf8))?["pkg"]?.count == AdvisoryParsers.maxAdvisoriesPerItem)
    }
}

// MARK: - Lookup with stubbed transport

@Suite("Advisory lookup (npm / pnpm)")
struct NpmLookupTests {
    func bulk() throws -> Data { try fixtureData("npm-advisories-bulk.json") }

    @Test func oneBulkRequestForAllNpmAndPnpmItems() async throws {
        let data = try bulk()
        let fetcher = StubAdvisoryFetcher { _ in data }
        let results = [okResult(.npm, [npmItem("ms", "0.7.0", "2.1.3"), npmItem("lodash", "4.17.15", "4.17.21"), npmItem("nocurrent", nil, "2.0.0")]),
                       okResult(.pnpm, [npmItem("ms", "0.7.0", "2.1.3", source: .pnpm)]),
                       okResult(.homebrew, [UpdateItem(source: .homebrewFormula, name: "wget", currentVersion: "1", latestVersion: "2")])]
        let out = await AdvisoryLookup(fetcher: fetcher).enrich(results, previous: [])
        #expect(fetcher.calls == [.npmBulk(["ms": ["0.7.0"], "lodash": ["4.17.15"]])], "one POST, nil-version item skipped, same name+version once")
        let ms = out[0].items[0], lodash = out[0].items[1]
        #expect(ms.advisories.map(\.id) == ["GHSA-3fx5-fwvr-xrjg"], "the moderate one is not kept")
        #expect(ms.advisories[0].severity == .high && ms.isSecurityFix)
        #expect(Set(lodash.advisories.map(\.id)) == ["GHSA-35jh-r3h4-6jhm", "GHSA-p6mc-m468-83gw"], "r5fr (<=4.17.23) still covers the offered version")
        #expect(out[0].items[2].advisories.isEmpty)
        #expect(out[1].items[0].advisories.map(\.id) == ["GHSA-3fx5-fwvr-xrjg"], "pnpm uses the same answer")
        #expect(out[2].items[0].advisories.isEmpty)
    }

    @Test func offeredVersionStillVulnerableGetsNoBadge() async throws {
        let data = try bulk()
        let out = await AdvisoryLookup(fetcher: StubAdvisoryFetcher { _ in data }).enrich([okResult(.npm, [npmItem("ms", "0.7.0", "0.7.0-patch")])], previous: [])
        #expect(out[0].items[0].advisories.isEmpty)
        let later = await AdvisoryLookup(fetcher: StubAdvisoryFetcher { _ in data }).enrich([okResult(.npm, [npmItem("lodash", "4.17.15", "4.17.24")])], previous: [])
        #expect(later[0].items[0].advisories.count == 3, "past <=4.17.23 the third high advisory counts too")
    }

    @Test func installedAlreadySafeGetsNoBadge() async throws {
        let data = try bulk()
        let out = await AdvisoryLookup(fetcher: StubAdvisoryFetcher { _ in data }).enrich([okResult(.npm, [npmItem("ms", "2.1.3", "3.0.0")])], previous: [])
        #expect(out[0].items[0].advisories.isEmpty)
    }

    @Test func invalidNamesNeverReachTheRequest() async throws {
        let data = try bulk()
        let fetcher = StubAdvisoryFetcher { _ in data }
        _ = await AdvisoryLookup(fetcher: fetcher).enrich([okResult(.npm, [npmItem("bad name", "1.0.0"), npmItem("ok", "1.0.0 beta"), npmItem("fine", "1.0.0")])], previous: [])
        #expect(fetcher.calls == [.npmBulk(["fine": ["1.0.0"]])])
    }

    @Test func failedSourcesAreLeftAlone() async throws {
        let fetcher = StubAdvisoryFetcher { _ in Data() }
        let failed = SourceResult.failed(.npm, "boom")
        let out = await AdvisoryLookup(fetcher: fetcher).enrich([failed], previous: [])
        #expect(out == [failed] && fetcher.calls.isEmpty)
    }

    @Test(arguments: [AdvisoryFetchError.rateLimited, .http(503), .transport, .tooLarge])
    func failureKeepsPreviousAdvisoriesOfUnchangedItems(_ error: AdvisoryFetchError) async {
        let kept = npmItem("next", "13.1.2", "16.4.6").withAdvisories([advisory("GHSA-3fx5-fwvr-xrjg", .critical)])
        let versionMoved = npmItem("other", "1.0.0", "2.0.0").withAdvisories([advisory("GHSA-35jh-r3h4-6jhm")])
        let previous = [okResult(.npm, [kept, versionMoved])]
        let fresh = [okResult(.npm, [npmItem("next", "13.1.2", "16.4.6"), npmItem("other", "1.0.0", "2.1.0"), npmItem("brandnew", "1.0.0", "2.0.0")])]
        let out = await AdvisoryLookup(fetcher: StubAdvisoryFetcher { _ in throw error }).enrich(fresh, previous: previous)
        #expect(out[0].items[0].advisories == kept.advisories, "unchanged item keeps its advisories")
        #expect(out[0].items[1].advisories.isEmpty, "offered version moved: dropped")
        #expect(out[0].items[2].advisories.isEmpty)
        #expect(out[0].status == .ok && out[0].items.count == 3, "the source itself is untouched")
    }

    @Test func unreadableResponseCountsAsAFailure() async {
        let kept = npmItem("next", "13.1.2", "16.4.6").withAdvisories([advisory("GHSA-3fx5-fwvr-xrjg")])
        let out = await AdvisoryLookup(fetcher: StubAdvisoryFetcher { _ in Data("<html>".utf8) })
            .enrich([okResult(.npm, [npmItem("next", "13.1.2", "16.4.6")])], previous: [okResult(.npm, [kept])])
        #expect(out[0].items[0].advisories == kept.advisories)
    }

    @Test func successfulEmptyAnswerClearsOldAdvisories() async {
        let old = npmItem("next", "13.1.2", "16.4.6").withAdvisories([advisory("GHSA-3fx5-fwvr-xrjg")])
        let out = await AdvisoryLookup(fetcher: StubAdvisoryFetcher { _ in Data("{}".utf8) })
            .enrich([okResult(.npm, [npmItem("next", "13.1.2", "16.4.6")])], previous: [okResult(.npm, [old])])
        #expect(out[0].items[0].advisories.isEmpty, "a real 'no advisories' answer is not a failure")
    }

    @Test func noNpmItemsMeansNoRequest() async {
        let fetcher = StubAdvisoryFetcher { _ in Data() }
        _ = await AdvisoryLookup(fetcher: fetcher).enrich([okResult(.npm, [])], previous: [])
        #expect(fetcher.calls.isEmpty)
    }
}

@Suite("Advisory lookup (uv)")
struct UvLookupTests {
    func uvItem(_ latest: String = "2.34.0", name: String = "requests", current: String = "2.19.0") -> UpdateItem {
        UpdateItem(source: .uv, name: name, currentVersion: current, latestVersion: latest)
    }

    func fetcher(github: Data? = nil, pypi: Data? = nil, nvd: Data? = nil) throws -> StubAdvisoryFetcher {
        let g = try github ?? fixtureData("github-advisories-requests-2.19.0.json")
        let p = try pypi ?? fixtureData("pypi-requests-2.19.0.json")
        let n = try nvd ?? fixtureData("nvd-CVE-2018-18074.json")
        return StubAdvisoryFetcher { e in
            switch e {
            case .githubPip: g
            case .pypiVersion: p
            case .nvd: n
            case .npmBulk: throw AdvisoryFetchError.invalidInput
            }
        }
    }

    @Test func requestsBadgesOnlyTheHighAdvisoryAndDedupesAliases() async throws {
        let f = try fetcher()
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uvItem()])], previous: [])
        let advs = out[0].items[0].advisories
        #expect(advs.count == 1, "four medium ones never badge; GHSA + PYSEC + CVE of the high one count once")
        #expect(advs[0].id == "CVE-2018-18074" && advs[0].severity == .high)
        #expect(Set(advs[0].ids) == ["CVE-2018-18074", "GHSA-x84v-xcm2-53pg"])
        #expect(advs[0].url?.absoluteString == "https://nvd.nist.gov/vuln/detail/CVE-2018-18074")
        #expect(f.calls == [.githubPip(name: "requests", version: "2.19.0"), .pypiVersion(name: "requests", version: "2.19.0")],
                "every PyPI entry has a GHSA alias or a GitHub-returned id: no NVD call")
    }

    @Test func offeredVersionInsideTheRangeGetsNoBadge() async throws {
        let out = await AdvisoryLookup(fetcher: try fetcher()).enrich([okResult(.uv, [uvItem("2.19.1")])], previous: [])
        #expect(out[0].items[0].advisories.isEmpty, "<= 2.19.1 still covers 2.19.1")
    }

    @Test func pypiOnlyEntryGetsSeverityFromNvd() async throws {
        let pypi = #"{"vulnerabilities":[{"id":"PYSEC-2018-28","aliases":["CVE-2018-18074"],"fixed_in":["2.20.0"],"summary":"Redirect leaks Authorization","details":"d","withdrawn":null}]}"#
        let f = try fetcher(github: Data("[]".utf8), pypi: Data(pypi.utf8))
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uvItem("2.20.0")])], previous: [])
        let advs = out[0].items[0].advisories
        #expect(advs.map(\.id) == ["CVE-2018-18074"] && advs[0].severity == .high && advs[0].summary == "Redirect leaks Authorization")
        #expect(f.calls.contains(.nvd(cve: "CVE-2018-18074")))
    }

    @Test func pypiOnlyEntryStillVulnerableAtTheOfferedVersionGetsNoBadge() async throws {
        let pypi = #"{"vulnerabilities":[{"id":"PYSEC-2018-28","aliases":["CVE-2018-18074"],"fixed_in":["2.20.0"],"withdrawn":null}]}"#
        let out = await AdvisoryLookup(fetcher: try fetcher(github: Data("[]".utf8), pypi: Data(pypi.utf8))).enrich([okResult(.uv, [uvItem("2.19.5")])], previous: [])
        #expect(out[0].items[0].advisories.isEmpty)
    }

    @Test func pypiOnlyEntryWithoutCveHasNoSeverityAndNoBadge() async throws {
        let pypi = #"{"vulnerabilities":[{"id":"PYSEC-2018-28","aliases":[],"fixed_in":["2.20.0"],"withdrawn":null}]}"#
        let f = try fetcher(github: Data("[]".utf8), pypi: Data(pypi.utf8))
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uvItem("2.20.0")])], previous: [])
        #expect(out[0].items[0].advisories.isEmpty)
        #expect(!f.calls.contains { if case .nvd = $0 { true } else { false } })
    }

    /// M1 (review fix): an NVD transport failure / 403 / 429 is an incomplete lookup, so the previous advisory of an
    /// unchanged item is carried forward. Only "NVD answered with no usable metrics" means no badge.
    @Test func nvdFailureKeepsPreviousButNoMetricsMeansNoBadge() async throws {
        let pypi = #"{"vulnerabilities":[{"id":"PYSEC-2018-28","aliases":["CVE-2018-18074"],"fixed_in":["2.20.0"],"withdrawn":null}]}"#
        let previous = UpdateItem(source: .uv, name: "requests", currentVersion: "2.19.0", latestVersion: "2.20.0").withAdvisories([advisory("CVE-2018-18074")])
        let failing = StubAdvisoryFetcher { e in
            if case .nvd = e { throw AdvisoryFetchError.rateLimited }
            if case .githubPip = e { return Data("[]".utf8) }
            return Data(pypi.utf8)
        }
        let out = await AdvisoryLookup(fetcher: failing).enrich([okResult(.uv, [uvItem("2.20.0")])], previous: [okResult(.uv, [previous])])
        #expect(out[0].items[0].advisories == previous.advisories, "NVD failed (429): incomplete lookup, previous advisory carried forward")
        let noMetrics = try fetcher(github: Data("[]".utf8), pypi: Data(pypi.utf8), nvd: Data(#"{"vulnerabilities":[{"cve":{"metrics":{}}}]}"#.utf8))
        #expect(await AdvisoryLookup(fetcher: noMetrics).enrich([okResult(.uv, [uvItem("2.20.0")])], previous: [])[0].items[0].advisories.isEmpty)
    }

    @Test func pypiOnlyEntryWithAGhsaAliasGitHubDidNotReturnIsNotLookedUp() async throws {
        let pypi = #"{"vulnerabilities":[{"id":"PYSEC-2018-28","aliases":["CVE-2018-18074","GHSA-x84v-xcm2-53pg"],"fixed_in":["2.20.0"],"withdrawn":null}]}"#
        let f = try fetcher(github: Data("[]".utf8), pypi: Data(pypi.utf8))
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uvItem("2.20.0")])], previous: [])
        #expect(out[0].items[0].advisories.isEmpty)
        #expect(!f.calls.contains(.nvd(cve: "CVE-2018-18074")))
    }

    @Test func pypiOnlyEntryThatGitHubAlreadyReturnedIsNotLookedUpAgain() async throws {
        // No GHSA alias on the PyPI side, but GitHub returned the same CVE (here with a severity that earns nothing).
        let gh = #"[{"ghsa_id":"GHSA-x84v-xcm2-53pg","cve_id":"CVE-2018-18074","severity":"medium","summary":"s","vulnerabilities":[{"package":{"ecosystem":"pip","name":"requests"},"vulnerable_version_range":"<= 2.19.1","first_patched_version":"2.20.0"}]}]"#
        let pypi = #"{"vulnerabilities":[{"id":"PYSEC-2018-28","aliases":["CVE-2018-18074"],"fixed_in":["2.20.0"],"withdrawn":null}]}"#
        let f = try fetcher(github: Data(gh.utf8), pypi: Data(pypi.utf8))
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uvItem("2.20.0")])], previous: [])
        #expect(out[0].items[0].advisories.isEmpty, "GitHub's severity decides; NVD must not overrule it")
        #expect(!f.calls.contains(.nvd(cve: "CVE-2018-18074")))
    }

    @Test func withdrawnAdvisoriesAreIgnored() async throws {
        let gh = #"[{"ghsa_id":"GHSA-x84v-xcm2-53pg","cve_id":"CVE-2018-18074","severity":"high","summary":"s","withdrawn_at":"2024-01-01T00:00:00Z","vulnerabilities":[{"package":{"ecosystem":"pip","name":"requests"},"vulnerable_version_range":"<= 2.19.1","first_patched_version":"2.20.0"}]}]"#
        let pypi = #"{"vulnerabilities":[{"id":"PYSEC-2019-1","aliases":["CVE-2019-0001"],"fixed_in":["2.20.0"],"withdrawn":"2024-01-01T00:00:00Z"}]}"#
        let f = try fetcher(github: Data(gh.utf8), pypi: Data(pypi.utf8))
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uvItem("2.20.0")])], previous: [])
        #expect(out[0].items[0].advisories.isEmpty)
        #expect(!f.calls.contains(.nvd(cve: "CVE-2019-0001")), "a withdrawn entry costs no NVD call")
    }

    @Test func advisoryOfAnotherPackageIsIgnored() async throws {
        let gh = #"[{"ghsa_id":"GHSA-x84v-xcm2-53pg","cve_id":"CVE-2018-18074","severity":"critical","summary":"s","vulnerabilities":[{"package":{"ecosystem":"pip","name":"urllib3"},"vulnerable_version_range":"< 99","first_patched_version":"99"}]}]"#
        let out = await AdvisoryLookup(fetcher: try fetcher(github: Data(gh.utf8), pypi: Data(#"{"vulnerabilities":[]}"#.utf8))).enrich([okResult(.uv, [uvItem()])], previous: [])
        #expect(out[0].items[0].advisories.isEmpty)
    }

    @Test func projectNamesAreNormalised() async throws {
        let gh = #"[{"ghsa_id":"GHSA-x84v-xcm2-53pg","cve_id":"CVE-2018-18074","severity":"high","summary":"s","vulnerabilities":[{"package":{"ecosystem":"pip","name":"Foo_Bar"},"vulnerable_version_range":"< 2.0","first_patched_version":"2.0"}]}]"#
        let out = await AdvisoryLookup(fetcher: try fetcher(github: Data(gh.utf8), pypi: Data(#"{"vulnerabilities":[]}"#.utf8)))
            .enrich([okResult(.uv, [uvItem("2.0", name: "foo-bar", current: "1.0")])], previous: [])
        #expect(out[0].items[0].advisories.count == 1)
    }

    @Test(arguments: [AdvisoryFetchError.rateLimited, .http(500), .transport])
    func failureKeepsPreviousAdvisories(_ error: AdvisoryFetchError) async throws {
        let old = uvItem().withAdvisories([advisory("CVE-2018-18074")])
        let f = StubAdvisoryFetcher { _ in throw error }
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uvItem(), uvItem(name: "fresh")])], previous: [okResult(.uv, [old])])
        #expect(out[0].items[0].advisories == old.advisories)
        #expect(out[0].items[1].advisories.isEmpty)
        #expect(out[0].status == .ok)
    }

    @Test func pypiFailureAfterGithubSuccessAlsoKeepsPrevious() async throws {
        let old = uvItem().withAdvisories([advisory("CVE-2018-18074")])
        let g = try fixtureData("github-advisories-requests-2.19.0.json")
        let f = StubAdvisoryFetcher { e in if case .githubPip = e { return g }; throw AdvisoryFetchError.transport }
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uvItem("2.34.0")])], previous: [okResult(.uv, [old])])
        #expect(out[0].items[0].advisories == old.advisories)
    }

    @Test func invalidNameSendsNothing() async throws {
        let f = try fetcher()
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uvItem(name: "bad/name")])], previous: [])
        #expect(f.calls.isEmpty && out[0].items[0].advisories.isEmpty)
    }

    @Test func nvdCallsPerCheckAreCapped() async throws {
        let entries = (1...10).map { #"{"id":"PYSEC-2020-\#($0)","aliases":["CVE-2020-\#(1000 + $0)"],"fixed_in":["2.0"],"withdrawn":null}"# }
        let pypi = #"{"vulnerabilities":["# + entries.joined(separator: ",") + "]}"
        let f = try fetcher(github: Data("[]".utf8), pypi: Data(pypi.utf8))
        _ = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uvItem("2.0", current: "1.0")])], previous: [])
        #expect(f.calls.filter { if case .nvd = $0 { true } else { false } }.count == AdvisoryLookup.maxNVDLookups)
    }
}

// MARK: - Notification copy

@Suite("Security notification copy")
struct SecurityNotificationTests {
    func secItem(_ name: String, _ severity: AdvisorySeverity, _ id: String) -> UpdateItem {
        npmItem(name, "1.0.0", "2.0.0").withAdvisories([advisory(id, severity)])
    }
    func mac(_ label: String = "macOS26.6.1-a") -> UpdateItem {
        UpdateItem(source: .macOS, name: label, displayName: "macOS Tahoe 26.6.1 (a)", currentVersion: nil, latestVersion: "26.6.1 (a)", notifyOnly: .macOS, securityOnlyRelease: true)
    }
    func message(new: [UpdateItem], current: [UpdateItem], notified: Set<String> = []) -> SecurityNotification? {
        NewItems.securityMessage(newItems: new, current: [okResult(.npm, current)], notified: notified)
    }

    @Test func titleAndBodyWithOtherUpdates() {
        let next = secItem("next", .critical, "CVE-2020-0001"), serve = secItem("serve", .high, "CVE-2020-0002")
        let others = (1...9).map { npmItem("o\($0)") }
        let m = message(new: [next, serve] + others, current: [next, serve] + others)
        #expect(m?.title == "2 security fixes")
        #expect(m?.body == "next, serve · 9 other updates")
        #expect(m?.notifiedKeys == ["npm:next|CVE-2020-0001", "npm:serve|CVE-2020-0002"])
    }

    @Test func singularAndNoOthers() {
        let next = secItem("next", .critical, "CVE-2020-0001")
        let m = message(new: [next], current: [next])
        #expect(m?.title == "1 security fix" && m?.body == "next")
        let one = message(new: [next, npmItem("x")], current: [next])
        #expect(one?.body == "next · 1 other update")
    }

    @Test func moreThanTwoNames() {
        let items = [secItem("pm2", .high, "CVE-2020-0001"), secItem("next", .critical, "CVE-2020-0002")]
            + (3...6).map { secItem("p\($0)", .high, "CVE-2020-000\($0)") }
        let m = message(new: items, current: items)
        #expect(m?.title == "6 security fixes")
        #expect(m?.body == "next, p3 and 4 more", "critical first, then by name")
    }

    @Test func sortedBySeverityThenName() {
        let items = [secItem("zeta", .critical, "CVE-2020-0001"), secItem("alpha", .high, "CVE-2020-0002"), secItem("beta", .high, "CVE-2020-0003")]
        #expect(message(new: items, current: items)?.body == "zeta, alpha and 1 more")
        let two = Array(items.prefix(2))
        #expect(message(new: two, current: two)?.body == "zeta, alpha")
    }

    @Test func macOnlyTitle() {
        let m = NewItems.securityMessage(newItems: [mac()], current: [okResult(.macOS, [mac()])], notified: [])
        #expect(m?.title == "Security-only macOS release")
        #expect(m?.body == "macOS Tahoe 26.6.1 (a)")
        #expect(m?.notifiedKeys == ["macOS:macOS26.6.1-a|macOS26.6.1-a"])
    }

    @Test func mixedMacAndPackageUsesTheCount() {
        let next = secItem("next", .high, "CVE-2020-0001")
        let m = NewItems.securityMessage(newItems: [next, mac()], current: [okResult(.npm, [next]), okResult(.macOS, [mac()])], notified: [])
        #expect(m?.title == "2 security fixes")
        #expect(m?.body == "next, macOS Tahoe 26.6.1 (a)")
    }

    @Test func nothingNewMeansNoSecurityMessage() {
        let next = secItem("next", .critical, "CVE-2020-0001")
        #expect(message(new: [next], current: [next], notified: ["npm:next|CVE-2020-0001"]) == nil, "already notified")
        #expect(message(new: [], current: [npmItem("x")]) == nil, "no advisory at all")
        #expect(NewItems.securityMessage(newItems: [mac()], current: [okResult(.macOS, [mac()])], notified: ["macOS:macOS26.6.1-a|macOS26.6.1-a"]) == nil)
    }

    @Test func anAliasOfAnAnnouncedAdvisoryIsNotNew() {
        let next = npmItem("next").withAdvisories([advisory("CVE-2020-0001", .high, "s", extra: ["GHSA-3fx5-fwvr-xrjg"])])
        #expect(message(new: [], current: [next], notified: ["npm:next|GHSA-3fx5-fwvr-xrjg"]) == nil)
        #expect(message(new: [], current: [next], notified: [])?.notifiedKeys == ["npm:next|CVE-2020-0001", "npm:next|GHSA-3fx5-fwvr-xrjg"])
    }

    @Test func aKnownItemWithANewAdvisoryNotifies() {
        let next = secItem("next", .high, "CVE-2020-0009")
        let m = message(new: [], current: [next], notified: ["npm:next|CVE-2020-0001"])
        #expect(m?.title == "1 security fix" && m?.body == "next")
    }

    @Test func failedSourceContributesNothing() {
        let next = secItem("next", .high, "CVE-2020-0001")
        let failed = SourceResult(target: .npm, status: .failed("x"), items: [next])
        #expect(NewItems.securityMessage(newItems: [], current: [failed], notified: []) == nil)
    }

    @Test func existingMessageIsUnchanged() {
        #expect(NewItems.message(for: [npmItem("a")])?.title == "1 new update")
    }
}

// MARK: - Live endpoints (BUMPBAR_INTEGRATION=1)

@Suite("Advisory integration (real endpoints)", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["BUMPBAR_INTEGRATION"] == "1"))
struct AdvisoryIntegrationTests {
    let fetcher = URLSessionAdvisoryFetcher()

    @Test func npmBulkEndpoint() async throws {
        let data = try await fetcher.fetch(.npmBulk(["ms": ["0.7.0"], "lodash": ["4.17.15"]]))
        let parsed = try #require(AdvisoryParsers.parseNpmBulk(data))
        print("integration npm bulk: ms=\(parsed["ms"]?.count ?? -1) lodash=\(parsed["lodash"]?.count ?? -1)")
        #expect(parsed["ms"]?.contains { $0.ghsa == "GHSA-3fx5-fwvr-xrjg" && $0.severity == .high } == true)
        #expect(parsed["lodash"]?.isEmpty == false)
        let out = await AdvisoryLookup(fetcher: fetcher).enrich([okResult(.npm, [npmItem("ms", "0.7.0", "2.1.3")])], previous: [])
        #expect(out[0].items[0].advisories.map(\.id).contains("GHSA-3fx5-fwvr-xrjg"))
    }

    @Test func githubAdvisoriesEndpoint() async throws {
        let data: Data
        do { data = try await fetcher.fetch(.githubPip(name: "requests", version: "2.19.0")) } catch AdvisoryFetchError.rateLimited {
            try Test.cancel("rate limited: github (60/h)")
        }
        let parsed = try #require(AdvisoryParsers.parseGitHub(data))
        print("integration github requests@2.19.0: \(parsed.count) advisories")
        #expect(parsed.contains { $0.ghsa == "GHSA-x84v-xcm2-53pg" && $0.severity == .high })
    }

    @Test func pypiVersionEndpoint() async throws {
        let data = try await fetcher.fetch(.pypiVersion(name: "requests", version: "2.19.0"))
        let parsed = try #require(AdvisoryParsers.parsePyPI(data))
        print("integration pypi requests/2.19.0: \(parsed.count) vulnerabilities")
        #expect(parsed.contains { $0.ids.contains("CVE-2018-18074") })
    }

    @Test func nvdEndpoint() async throws {
        let data: Data
        do { data = try await fetcher.fetch(.nvd(cve: "CVE-2018-18074")) } catch AdvisoryFetchError.rateLimited {
            try Test.cancel("rate limited: nvd")
        }
        #expect(AdvisoryParsers.parseNVDSeverity(data) == .high)
    }

    @Test func uvEndToEndForRequests() async throws {
        do { _ = try await fetcher.fetch(.githubPip(name: "requests", version: "2.19.0")) } catch AdvisoryFetchError.rateLimited {
            try Test.cancel("rate limited: uv end-to-end, GitHub (60/h)")
        }
        let item = UpdateItem(source: .uv, name: "requests", currentVersion: "2.19.0", latestVersion: "2.34.0")
        let out = await AdvisoryLookup(fetcher: fetcher).enrich([okResult(.uv, [item])], previous: [])
        let advs = out[0].items[0].advisories
        print("integration uv requests: \(advs.map(\.id))")
        #expect(!advs.isEmpty, "GitHub answered, so the lookup must find the high advisory")
        #expect(advs.contains { $0.ids.contains("GHSA-x84v-xcm2-53pg") && $0.severity == .high })
    }

    @Test func hostileNameIsRefusedBeforeAnyRequest() async {
        await #expect(throws: AdvisoryFetchError.invalidInput) { _ = try await fetcher.fetch(.githubPip(name: "../x", version: "1.0")) }
    }
}

// MARK: - Real URLSessionAdvisoryFetcher through a URLProtocol stub

/// Serves canned answers to a real `URLSession` (no network). The handler is static: suites using it are serialized.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    enum Answer {
        case http(status: Int, headers: [String: String], chunks: [Data])
        case nonHTTP
        case failure(URLError.Code)
    }
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest, Data?) -> Answer)?
    nonisolated(unsafe) static var seen: [(request: URLRequest, body: Data?)] = []
    private static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func bodyData() -> Data? {
        if let b = request.httpBody { return b }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open(); defer { stream.close() }
        var data = Data(); var buf = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable { let n = stream.read(&buf, maxLength: buf.count); if n <= 0 { break }; data.append(buf, count: n) }
        return data
    }

    override func startLoading() {
        let body = bodyData()
        Self.lock.withLock { Self.seen.append((request, body)) }
        let answer = Self.lock.withLock { Self.handler }?(request, body) ?? .failure(.badServerResponse)
        switch answer {
        case .http(let status, let headers, let chunks):
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for c in chunks { client?.urlProtocol(self, didLoad: c) }
            client?.urlProtocolDidFinishLoading(self)
        case .nonHTTP:
            client?.urlProtocol(self, didReceive: URLResponse(url: request.url!, mimeType: "text/plain", expectedContentLength: 2, textEncodingName: nil), cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("ok".utf8))
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        }
    }

    static func reset(_ h: @escaping @Sendable (URLRequest, Data?) -> Answer) {
        lock.withLock { handler = h; seen = [] }
    }
}

@Suite("URLSessionAdvisoryFetcher (URLProtocol stub)", .serialized)
struct URLSessionFetcherTests {
    func fetcher(maxBytes: Int = 1000) -> URLSessionAdvisoryFetcher {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSessionAdvisoryFetcher(session: URLSession(configuration: config), maxBytes: maxBytes)
    }
    let github = AdvisoryEndpoint.githubPip(name: "requests", version: "2.19.0")

    func status(_ code: Int) async -> AdvisoryFetchError? {
        StubURLProtocol.reset { _, _ in .http(status: code, headers: [:], chunks: [Data("{}".utf8)]) }
        do { _ = try await fetcher().fetch(github); return nil } catch { return error as? AdvisoryFetchError }
    }

    @Test func okReturnsTheBody() async throws {
        StubURLProtocol.reset { _, _ in .http(status: 200, headers: [:], chunks: [Data("[1,".utf8), Data("2]".utf8)]) }
        #expect(try await fetcher().fetch(github) == Data("[1,2]".utf8))
    }

    @Test func forbiddenAndTooManyRequestsAreRateLimited() async {
        #expect(await status(403) == .rateLimited)
        #expect(await status(429) == .rateLimited)
    }

    @Test func otherStatusesAreHttpFailures() async {
        #expect(await status(500) == .http(500))
        #expect(await status(503) == .http(503))
        #expect(await status(404) == .http(404))
        #expect(await status(301) == .http(301))
    }

    @Test func streamedBodyOverTheCapIsTooLarge() async {
        StubURLProtocol.reset { _, _ in .http(status: 200, headers: [:], chunks: (0..<10).map { _ in Data(repeating: 65, count: 300) }) }
        await #expect(throws: AdvisoryFetchError.tooLarge) { _ = try await fetcher(maxBytes: 1000).fetch(github) }
    }

    @Test func bodyExactlyAtTheCapIsAccepted() async throws {
        StubURLProtocol.reset { _, _ in .http(status: 200, headers: [:], chunks: [Data(repeating: 65, count: 1000)]) }
        #expect(try await fetcher(maxBytes: 1000).fetch(github).count == 1000)
    }

    @Test func declaredContentLengthOverTheCapIsTooLarge() async {
        StubURLProtocol.reset { _, _ in .http(status: 200, headers: ["Content-Length": "5000"], chunks: [Data("{}".utf8)]) }
        await #expect(throws: AdvisoryFetchError.tooLarge) { _ = try await fetcher(maxBytes: 1000).fetch(github) }
    }

    @Test func nonHttpResponseAndTransportErrorsAreTransportFailures() async {
        StubURLProtocol.reset { _, _ in .nonHTTP }
        await #expect(throws: AdvisoryFetchError.transport) { _ = try await fetcher().fetch(github) }
        StubURLProtocol.reset { _, _ in .failure(.notConnectedToInternet) }
        await #expect(throws: AdvisoryFetchError.transport) { _ = try await fetcher().fetch(github) }
        StubURLProtocol.reset { _, _ in .failure(.timedOut) }
        await #expect(throws: AdvisoryFetchError.transport) { _ = try await fetcher().fetch(github) }
    }

    @Test func npmPostHasTheRightMethodHeadersAndBody() async throws {
        StubURLProtocol.reset { _, _ in .http(status: 200, headers: [:], chunks: [Data("{}".utf8)]) }
        _ = try await fetcher().fetch(.npmBulk(["ms": ["0.7.0"]]))
        let seen = try #require(StubURLProtocol.seen.first)
        #expect(seen.request.httpMethod == "POST")
        #expect(seen.request.url?.absoluteString == "https://registry.npmjs.org/-/npm/v1/security/advisories/bulk")
        #expect(seen.request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(seen.request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(seen.request.value(forHTTPHeaderField: "User-Agent") == "Bumpbar")
        #expect(seen.request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(seen.request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(try JSONSerialization.jsonObject(with: try #require(seen.body)) as? [String: [String]] == ["ms": ["0.7.0"]])
    }

    @Test func getRequestsCarryNoBodyAndNoCredentials() async throws {
        StubURLProtocol.reset { _, _ in .http(status: 200, headers: [:], chunks: [Data("[]".utf8)]) }
        _ = try await fetcher().fetch(github)
        _ = try await fetcher().fetch(.nvd(cve: "CVE-2018-18074"))
        #expect(StubURLProtocol.seen.count == 2)
        for s in StubURLProtocol.seen {
            #expect(s.request.httpMethod == "GET" && (s.body ?? Data()).isEmpty)
            #expect(s.request.value(forHTTPHeaderField: "Authorization") == nil && s.request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(s.request.value(forHTTPHeaderField: "User-Agent") == "Bumpbar")
        }
        #expect(StubURLProtocol.seen[0].request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
    }

    @Test func invalidInputSendsNothing() async {
        StubURLProtocol.reset { _, _ in .http(status: 200, headers: [:], chunks: []) }
        await #expect(throws: AdvisoryFetchError.invalidInput) { _ = try await fetcher().fetch(.githubPip(name: "..", version: "1.0")) }
        #expect(StubURLProtocol.seen.isEmpty)
    }
}
