import Foundation
import Testing
@testable import BumpbarCore

private func uv(_ name: String = "requests", current: String = "2.19.0", latest: String = "2.20.0") -> UpdateItem {
    UpdateItem(source: .uv, name: name, currentVersion: current, latestVersion: latest)
}

private func pypiEntry(_ n: Int, fixed: String = "2.20.0") -> String {
    #"{"id":"PYSEC-2020-\#(n)","aliases":["CVE-2020-\#(1000 + n)"],"fixed_in":["\#(fixed)"],"summary":"entry \#(n)","withdrawn":null}"#
}

private func pypiBody(_ entries: [String]) -> Data { Data((#"{"vulnerabilities":["# + entries.joined(separator: ",") + "]}").utf8) }

private let nvdHigh = Data(#"{"vulnerabilities":[{"cve":{"metrics":{"cvssMetricV31":[{"cvssData":{"baseSeverity":"HIGH"}}]}}}]}"#.utf8)

private func isNVD(_ e: AdvisoryEndpoint) -> Bool { if case .nvd = e { true } else { false } }

/// Review fixes M1-M3, L1-L7 and the per-item notification keys.
@Suite("Review fixes: NVD incomplete lookups (M1, M2)")
struct NvdIncompleteTests {
    func run(error: AdvisoryFetchError, previousLatest: String = "2.20.0") async -> [SecurityAdvisory] {
        let previous = uv(latest: previousLatest).withAdvisories([advisory("CVE-2020-1001", .high, "old")])
        let f = StubAdvisoryFetcher { e in
            switch e {
            case .githubPip: Data("[]".utf8)
            case .pypiVersion: pypiBody([pypiEntry(1)])
            case .nvd: throw error
            case .npmBulk: throw AdvisoryFetchError.invalidInput
            }
        }
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uv()])], previous: [okResult(.uv, [previous])])
        return out[0].items[0].advisories
    }

    @Test(arguments: [AdvisoryFetchError.rateLimited, .transport, .http(503), .tooLarge])
    func nvdFailureCarriesThePreviousAdvisoryForward(_ error: AdvisoryFetchError) async {
        #expect(await run(error: error).map(\.id) == ["CVE-2020-1001"])
    }

    @Test func changedItemDoesNotCarryForward() async {
        #expect(await run(error: .rateLimited, previousLatest: "2.19.5").isEmpty, "offered version differs: nothing to carry")
    }

    @Test func nvdWithoutUsableMetricsClearsThePreviousAdvisory() async {
        let previous = uv().withAdvisories([advisory("CVE-2020-1001", .high, "old")])
        let f = StubAdvisoryFetcher { e in
            switch e {
            case .githubPip: Data("[]".utf8)
            case .pypiVersion: pypiBody([pypiEntry(1)])
            default: Data(#"{"vulnerabilities":[{"cve":{"metrics":{}}}]}"#.utf8)
            }
        }
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uv()])], previous: [okResult(.uv, [previous])])
        #expect(out[0].items[0].advisories.isEmpty)
    }

    @Test func entriesBeyondTheNvdBudgetKeepTheirPreviousAdvisory() async {
        let entries = (1...6).map { pypiEntry($0) }
        let previous = uv().withAdvisories((1...6).map { advisory("CVE-2020-\(1000 + $0)", .high, "old \($0)") })
        let f = StubAdvisoryFetcher { e in
            switch e {
            case .githubPip: Data("[]".utf8)
            case .pypiVersion: pypiBody(entries)
            default: nvdHigh
            }
        }
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uv()])], previous: [okResult(.uv, [previous])])
        #expect(Set(out[0].items[0].advisories.map(\.id)) == Set((1...6).map { "CVE-2020-\(1000 + $0)" }), "all six: four fresh, two carried")
        #expect(f.calls.filter(isNVD).count == AdvisoryLookup.maxNVDLookups)
    }

    /// NVD answers 429 on the first request: the second eligible entry gets no NVD call and is carried as incomplete.
    @Test func nvdRateLimitStopsFurtherNvdCallsAndCarriesTheRest() async {
        let entries = (1...2).map { pypiEntry($0) }
        let previous = uv().withAdvisories((1...2).map { advisory("CVE-2020-\(1000 + $0)", .high, "old \($0)") })
        let f = StubAdvisoryFetcher { e in
            switch e {
            case .githubPip: Data("[]".utf8)
            case .pypiVersion: pypiBody(entries)
            default: throw AdvisoryFetchError.rateLimited
            }
        }
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uv()])], previous: [okResult(.uv, [previous])])
        #expect(f.calls.filter(isNVD).count == 1, "the second entry must not be sent to NVD after a 429")
        #expect(Set(out[0].items[0].advisories.map(\.id)) == ["CVE-2020-1001", "CVE-2020-1002"], "both carried from the previous check")
    }

    @Test func versionRuleRunsBeforeNvdBudgetIsSpent() async {
        // Entries 1-5 are not fixed by the offered 2.19.5 (fixed in 2.20.0); entry 6 is fixed there.
        let entries = (1...5).map { pypiEntry($0) } + [pypiEntry(6, fixed: "2.19.5")]
        let f = StubAdvisoryFetcher { e in
            switch e {
            case .githubPip: Data("[]".utf8)
            case .pypiVersion: pypiBody(entries)
            default: nvdHigh
            }
        }
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uv(latest: "2.19.5")])], previous: [])
        #expect(f.calls.filter(isNVD) == [.nvd(cve: "CVE-2020-1006")], "no NVD call for entries that cannot earn a badge")
        #expect(out[0].items[0].advisories.map(\.id) == ["CVE-2020-1006"])
    }

    @Test func noNvdCallWhenTheOfferedVersionDoesNotFix() async {
        let f = StubAdvisoryFetcher { e in
            switch e {
            case .githubPip: Data("[]".utf8)
            case .pypiVersion: pypiBody([pypiEntry(1)])
            default: nvdHigh
            }
        }
        _ = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uv(latest: "2.19.5")])], previous: [])
        #expect(f.calls.filter(isNVD).isEmpty)
    }
}

@Suite("Review fixes: concurrency, deadline, fail fast (M3)")
struct LookupSchedulingTests {
    /// Tracks how many requests are in flight at once.
    final class Gauge: @unchecked Sendable {
        private let lock = NSLock()
        private var current = 0, _peak = 0
        var peak: Int { lock.withLock { _peak } }
        func enter() { lock.withLock { current += 1; _peak = max(_peak, current) } }
        func leave() { lock.withLock { current -= 1 } }
    }

    final class SlowFetcher: AdvisoryFetching, @unchecked Sendable {
        let gauge = Gauge()
        let delay: Duration
        private let lock = NSLock()
        private var _calls: [AdvisoryEndpoint] = []
        init(delay: Duration) { self.delay = delay }
        var calls: [AdvisoryEndpoint] { lock.withLock { _calls } }
        func fetch(_ endpoint: AdvisoryEndpoint) async throws -> Data {
            lock.withLock { _calls.append(endpoint) }
            gauge.enter(); defer { gauge.leave() }
            try await Task.sleep(for: delay)
            switch endpoint {
            case .githubPip: return Data("[]".utf8)
            case .pypiVersion: return Data(#"{"vulnerabilities":[]}"#.utf8)
            default: return Data("{}".utf8)
            }
        }
    }

    @Test func uvItemsRunConcurrentlyButBounded() async {
        let f = SlowFetcher(delay: .milliseconds(80))
        let items = (1...12).map { uv("tool\($0)") }
        let start = ContinuousClock.now
        _ = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, items)], previous: [], maxConcurrent: 4)
        let elapsed = ContinuousClock.now - start
        #expect(f.gauge.peak == 4, "peak in flight \(f.gauge.peak)")
        #expect(elapsed < .milliseconds(12 * 2 * 80 - 200), "serial would take 1.9 s, got \(elapsed)")
    }

    @Test func deadlineKeepsPreviousAdvisoriesAndReturnsPromptly() async {
        let f = SlowFetcher(delay: .seconds(30))
        let old = uv("requests").withAdvisories([advisory("CVE-2018-18074")])
        let oldNpm = npmItem("next", "13.1.2", "16.4.6").withAdvisories([advisory("GHSA-3fx5-fwvr-xrjg")])
        let start = ContinuousClock.now
        let out = await AdvisoryLookup(fetcher: f).enrich(
            [okResult(.npm, [npmItem("next", "13.1.2", "16.4.6")]), okResult(.uv, [uv("requests"), uv("never-started-1"), uv("never-started-2")])],
            previous: [okResult(.npm, [oldNpm]), okResult(.uv, [old])], deadline: 0.3, maxConcurrent: 1)
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(out[0].items[0].advisories == oldNpm.advisories)
        #expect(out[1].items[0].advisories == old.advisories)
        #expect(out[1].items[1].advisories.isEmpty && out[1].items[2].advisories.isEmpty)
        #expect(out.map(\.status) == [.ok, .ok])
        #expect(f.calls.count == 1, "after the deadline no further request is started (calls: \(f.calls.count))")
    }

    @Test func firstRateLimitStopsFurtherGitHubRequests() async {
        let f = StubAdvisoryFetcher { e in if case .githubPip = e { throw AdvisoryFetchError.rateLimited }; return Data(#"{"vulnerabilities":[]}"#.utf8) }
        let old = uv("tool3").withAdvisories([advisory("CVE-2018-18074")])
        let items = (1...6).map { uv("tool\($0)") }
        let out = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, items)], previous: [okResult(.uv, [old])], maxConcurrent: 1)
        #expect(f.calls.filter { if case .githubPip = $0 { true } else { false } }.count == 1, "one 429 and the rest are not even tried")
        #expect(out[0].items[2].advisories == old.advisories, "skipped items keep previous")
    }

    @Test func transportFailureAlsoStopsGitHubRequests() async {
        let f = StubAdvisoryFetcher { e in if case .githubPip = e { throw AdvisoryFetchError.transport }; return Data() }
        _ = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, (1...5).map { uv("tool\($0)") })], previous: [], maxConcurrent: 1)
        #expect(f.calls.count == 1)
    }

    @Test func concurrentRunStopsAfterAtMostOneWindow() async {
        let f = StubAdvisoryFetcher { e in if case .githubPip = e { throw AdvisoryFetchError.rateLimited }; return Data() }
        _ = await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, (1...20).map { uv("tool\($0)") })], previous: [], maxConcurrent: 4)
        #expect(f.calls.count <= 4, "calls: \(f.calls.count)")
    }
}

@Suite("Review fixes: npm partial versions (L1)")
struct NpmPartialTests {
    @Test(arguments: [
        ("<=1.2", "1.2.9", true), ("<=1.2", "1.3.0", false), ("<=1.2", "1.3.0-beta", false), ("<=1", "1.9.9", true), ("<=1", "2.0.0", false),
        ("<1.2", "1.1.9", true), ("<1.2", "1.2.0", false), ("<1.2", "1.2.0-rc.1", false), ("<1", "0.9.9", true), ("<1", "1.0.0", false),
        (">1.2", "1.2.9", false), (">1.2", "1.3.0", true), (">1", "1.9.9", false), (">1", "2.0.0", true),
        (">=1.2", "1.2.0", true), (">=1.2", "1.1.9", false), (">=1", "1.0.0", true), (">=1", "0.9.9", false),
        ("1.2", "1.2.5", true), ("1.2", "1.3.0", false), ("1.2", "1.1.9", false), ("1", "1.9.9", true), ("1", "2.0.0", false),
        ("1.x", "1.9.9", true), ("1.x", "2.0.0", false), ("1.X", "1.0.0", true), ("1.*", "1.4.0", true), ("1.2.x", "1.2.9", true), ("1.2.x", "1.3.0", false),
        ("*", "0.0.1", true), ("x", "5.5.5", true), ("=1.2", "1.2.7", true), ("=1.2", "1.3.0", false),
        (">=1.x", "1.0.0", true), (">=1.x", "0.9.0", false), ("<1.x", "0.9.9", true), ("<1.x", "1.0.0", false), ("<=1.x", "1.9.9", true), ("<=1.x", "2.0.0", false),
        (">=1.2 <1.4", "1.3.9", true), (">=1.2 <1.4", "1.4.0", false), ("<1.2 || >=2", "2.5.0", true), ("<1.2 || >=2", "1.5.0", false),
        ("<=*", "9.9.9", true), (">=*", "0.0.1", true),
    ])
    func table(_ range: String, _ version: String, _ expected: Bool) {
        #expect(AdvisoryPolicy.npmRangeContains(range, version: version) == expected, "\(range) contains \(version)")
    }

    @Test(arguments: ["1.x.3", "x.2", "1.2.3.x", "1.2-beta", "1.x-beta", ">=x.1", "1.2.*.4"])
    func malformedPartialsAreNil(_ range: String) { #expect(AdvisoryPolicy.npmRangeContains(range, version: "1.2.3") == nil, "\(range)") }
}

@Suite("Review fixes: policy details (L2, L3)")
struct PolicyDetailTests {
    @Test func anyUnparsableRangeMeansNoBadge() {
        #expect(AdvisoryPolicy.pypiEarnsBadge(ranges: ["< 3.0", "junk"], installed: "2.1", offered: "3.0", severity: .high) == false)
        #expect(AdvisoryPolicy.pypiEarnsBadge(ranges: ["junk", "< 3.0"], installed: "2.1", offered: "3.0", severity: .high) == false)
        #expect(AdvisoryPolicy.pypiEarnsBadge(ranges: ["< 3.0"], installed: "2.1", offered: "3.0", severity: .high) == true)
        #expect(AdvisoryPolicy.pypiEarnsBadge(ranges: [], installed: "2.1", offered: "3.0", severity: .high) == false)
    }

    @Test(arguments: [
        (["2.7.5", "3.1.2"], "2.7.1", "3.0.0", false), (["2.7.5", "3.1.2"], "2.7.1", "3.1.2", true), (["2.7.5", "3.1.2"], "2.7.1", "2.7.5", true),
        (["2.7.5", "3.1.2"], "2.7.1", "2.7.9", true), (["2.7.5", "3.1.2"], "2.7.1", "2.8.0", false), (["2.7.5", "3.1.2"], "2.7.1", "4.0", true),
        (["2.7.5", "3.1.2"], "2.7.1", "2.7.4", false), (["2.7.5", "3.1.2"], "3.0.1", "3.1.2", true), (["2.7.5", "3.1.2"], "3.0.1", "3.0.9", false),
        (["2.20.0"], "2.19.0", "2.34.0", true), (["2.20.0"], "2.19.0", "2.19.9", false),
    ])
    func fixedInBranches(_ fixed: [String], _ installed: String, _ offered: String, _ expected: Bool) {
        #expect(AdvisoryPolicy.pypiFixedEarnsBadge(fixedIn: fixed, installed: installed, offered: offered, severity: .high) == expected,
                "\(fixed) \(installed)->\(offered)")
    }
}

@Suite("Review fixes: requests and payloads (L4, L5, L7)")
struct RequestDetailTests {
    @Test func plusIsEncodedInTheGitHubQuery() throws {
        let url = try AdvisoryEndpoint.githubPip(name: "torch", version: "1.0+cu121").request().url?.absoluteString
        #expect(url == "https://api.github.com/advisories?ecosystem=pip&affects=torch@1.0%2Bcu121&per_page=100")
    }

    @Test(arguments: [
        AdvisoryEndpoint.githubPip(name: ".", version: "1.0"), .githubPip(name: "..", version: "1.0"), .githubPip(name: "requests", version: "."),
        .githubPip(name: "requests", version: ".."), .githubPip(name: "...", version: "1.0"), .pypiVersion(name: "..", version: "1.0"),
        .pypiVersion(name: "requests", version: ".."), .pypiVersion(name: ".", version: "."),
    ])
    func dotOnlySegmentsAreRejected(_ e: AdvisoryEndpoint) { #expect(throws: AdvisoryFetchError.invalidInput) { try e.request() } }

    func github(_ vulnerability: String) -> Data {
        Data(#"[{"ghsa_id":"GHSA-x84v-xcm2-53pg","cve_id":"CVE-2018-18074","severity":"high","summary":"s","vulnerabilities":[\#(vulnerability)]}]"#.utf8)
    }

    func badges(_ vulnerability: String) async -> Int {
        let g = github(vulnerability)
        let f = StubAdvisoryFetcher { e in if case .githubPip = e { return g }; return Data(#"{"vulnerabilities":[]}"#.utf8) }
        return await AdvisoryLookup(fetcher: f).enrich([okResult(.uv, [uv()])], previous: [])[0].items[0].advisories.count
    }

    @Test func onlyPipEntriesForTheQueriedPackageCount() async {
        let range = #""vulnerable_version_range":"<= 2.19.1","first_patched_version":"2.20.0""#
        #expect(await badges(#"{"package":{"ecosystem":"pip","name":"requests"},\#(range)}"#) == 1)
        #expect(await badges(#"{"package":{"ecosystem":"npm","name":"requests"},\#(range)}"#) == 0, "same name in another ecosystem")
        #expect(await badges(#"{"package":{"name":"requests"},\#(range)}"#) == 0, "no ecosystem")
        #expect(await badges(#"{"package":{"ecosystem":"pip","name":"urllib3"},\#(range)}"#) == 0, "another package")
        #expect(await badges(#"{"package":{"ecosystem":"PIP","name":"Requests"},\#(range)}"#) == 1, "case and PEP 503 normalisation")
    }
}

@Suite("Review fixes: stored advisories are re-validated (L6)")
struct StoredAdvisoryTests {
    func decode(_ ids: String, summary: String = "plain", severity: String = "high") throws -> SecurityAdvisory {
        try JSONDecoder().decode(SecurityAdvisory.self, from: Data(#"{"id":"x","ids":\#(ids),"severity":"\#(severity)","summary":"\#(summary)"}"#.utf8))
    }

    @Test func invalidIdsAreDroppedOnDecode() throws {
        let a = try decode(#"["javascript:alert(1)","GHSA-x84v-xcm2-53pg","https://evil.io"]"#)
        #expect(a.ids == ["GHSA-x84v-xcm2-53pg"] && a.id == "GHSA-x84v-xcm2-53pg")
        #expect(a.url?.absoluteString == "https://github.com/advisories/GHSA-x84v-xcm2-53pg")
    }

    @Test func summaryIsSanitisedOnDecode() throws {
        let a = try decode(#"["CVE-2018-18074"]"#, summary: "a\\u0000b\\u202Ec   d")
        #expect(a.summary == "abc d")
        let long = try decode(#"["CVE-2018-18074"]"#, summary: String(repeating: "x", count: 5000))
        #expect(long.summary.count <= SecurityAdvisory.summaryLimit)
    }

    @Test func noValidIdThrows() {
        #expect(throws: DecodingError.self) { _ = try decode(#"["bad","also bad"]"#) }
        #expect(throws: DecodingError.self) { _ = try decode("[]") }
    }

    @Test func hostileAdvisoryIsDroppedButItsItemAndSiblingsLoad() throws {
        let json = """
        {"source":"npm","name":"next","displayName":"next","currentVersion":"1.0.0","latestVersion":"2.0.0","needsPassword":false,"restartRequired":false,
         "advisories":[{"id":"x","ids":["bad"],"severity":"high","summary":"s"},
                       {"id":"y","ids":["CVE-2018-18074"],"severity":"banana","summary":"s"},
                       {"id":"CVE-2018-18074","ids":["CVE-2018-18074"],"severity":"high","summary":"ok"}]}
        """
        let item = try JSONDecoder().decode(UpdateItem.self, from: Data(json.utf8))
        #expect(item.advisories.map(\.id) == ["CVE-2018-18074"] && item.advisories[0].summary == "ok")
    }

    @Test func encodeDecodeRoundTrip() throws {
        let a = advisory("CVE-2018-18074", .critical, "text", extra: ["GHSA-x84v-xcm2-53pg"])
        #expect(try JSONDecoder().decode(SecurityAdvisory.self, from: JSONEncoder().encode(a)) == a)
    }
}

@Suite("Review fixes: per-item notification keys")
struct PerItemNotificationTests {
    @Test func samePackageUnderAnotherSourceStillNotifies() {
        let npm = npmItem("next", "13.1.2", "16.4.6").withAdvisories([advisory("GHSA-3fx5-fwvr-xrjg")])
        let pnpm = npmItem("next", "13.1.2", "16.4.6", source: .pnpm).withAdvisories([advisory("GHSA-3fx5-fwvr-xrjg")])
        let first = NewItems.securityMessage(newItems: [], current: [okResult(.npm, [npm])], notified: [])
        #expect(first?.notifiedKeys == ["npm:next|GHSA-3fx5-fwvr-xrjg"])
        let second = NewItems.securityMessage(newItems: [], current: [okResult(.npm, [npm]), okResult(.pnpm, [pnpm])], notified: first!.notifiedKeys)
        #expect(second?.title == "1 security fix" && second?.notifiedKeys == ["pnpm:next|GHSA-3fx5-fwvr-xrjg"])
    }

    @Test func bodyListsEachNameOnceButTheCountIsPerItem() {
        let npm = npmItem("next", "13.1.2", "16.4.6").withAdvisories([advisory("GHSA-3fx5-fwvr-xrjg")])
        let pnpm = npmItem("next", "13.1.2", "16.4.6", source: .pnpm).withAdvisories([advisory("GHSA-3fx5-fwvr-xrjg")])
        let m = NewItems.securityMessage(newItems: [npm, pnpm], current: [okResult(.npm, [npm]), okResult(.pnpm, [pnpm])], notified: [])
        #expect(m?.title == "2 security fixes", "two installs, two items")
        #expect(m?.body == "next", "the name is listed once")
    }

    @Test func moreCountsUniqueNames() {
        let items = ["next", "serve", "pm2"].map { npmItem($0).withAdvisories([advisory("CVE-2020-000\($0.count)")]) }
            + [npmItem("next", source: .pnpm).withAdvisories([advisory("CVE-2020-0009")])]
        let m = NewItems.securityMessage(newItems: [], current: [okResult(.npm, Array(items.prefix(3))), okResult(.pnpm, [items[3]])], notified: [])
        #expect(m?.title == "4 security fixes")
        #expect(m?.body == "next, pm2 and 1 more")
    }
}
