import Foundation
import Testing
@testable import BumpbarCore

/// Shape of a real `GET /repos/comdevx/bumpbar/releases/latest` answer (relevant fields plus some noise).
private func releaseJSON(tag: String? = "v0.2.0", url: String? = "https://github.com/comdevx/bumpbar/releases/tag/v0.2.0",
                         draft: Bool? = false, prerelease: Bool? = false) -> Data {
    var fields: [String] = [
        #""url": "https://api.github.com/repos/comdevx/bumpbar/releases/460398588""#,
        #""id": 460398588"#,
        #""author": {"login": "comdevx", "id": 8242229, "type": "User", "html_url": "https://github.com/comdevx"}"#,
        #""target_commitish": "main""#,
        #""name": "Bumpbar 0.2.0""#,
        #""assets": [{"name": "Bumpbar-0.2.0.dmg", "browser_download_url": "https://github.com/comdevx/bumpbar/releases/download/v0.2.0/Bumpbar-0.2.0.dmg"}]"#,
        #""body": "Notes""#,
    ]
    if let tag { fields.append(#""tag_name": "\#(tag)""#) }
    if let url { fields.append(#""html_url": "\#(url)""#) }
    if let draft { fields.append(#""draft": \#(draft)"#) }
    if let prerelease { fields.append(#""prerelease": \#(prerelease)"#) }
    return Data("{\(fields.joined(separator: ","))}".utf8)
}

@Suite("Release parser")
struct ReleaseParserTests {
    @Test func realShapedResponseParses() {
        let r = ReleaseCheck.parse(releaseJSON())
        #expect(r == LatestRelease(version: "0.2.0", pageURL: URL(string: "https://github.com/comdevx/bumpbar/releases/tag/v0.2.0")!))
    }

    @Test func tagWithoutVAndWithCapitalV() {
        #expect(ReleaseCheck.parse(releaseJSON(tag: "0.3.1"))?.version == "0.3.1")
        #expect(ReleaseCheck.parse(releaseJSON(tag: "V1.0.0"))?.version == "1.0.0")
    }

    @Test func draftIsRejected() { #expect(ReleaseCheck.parse(releaseJSON(draft: true)) == nil) }
    @Test func prereleaseIsRejected() { #expect(ReleaseCheck.parse(releaseJSON(prerelease: true)) == nil) }
    @Test func missingTagIsRejected() { #expect(ReleaseCheck.parse(releaseJSON(tag: nil)) == nil) }
    @Test func emptyTagIsRejected() { #expect(ReleaseCheck.parse(releaseJSON(tag: "v")) == nil) }
    @Test func missingUrlIsRejected() { #expect(ReleaseCheck.parse(releaseJSON(url: nil)) == nil) }
    @Test func garbageIsRejected() {
        #expect(ReleaseCheck.parse(Data("not json".utf8)) == nil)
        #expect(ReleaseCheck.parse(Data(#"{"message":"Not Found"}"#.utf8)) == nil)
        #expect(ReleaseCheck.parse(Data()) == nil)
    }

    @Test(arguments: [
        "https://evil.example/comdevx/bumpbar/releases/tag/v0.2.0",              // foreign host
        "https://github.com.evil.example/comdevx/bumpbar/releases/tag/v0.2.0",   // lookalike host
        "https://evil@github.com/comdevx/bumpbar/releases/tag/v0.2.0",           // credentials in the URL
        "https://github.com:8443/comdevx/bumpbar/releases/tag/v0.2.0",           // foreign port
        "https://github.com/evil/bumpbar/releases/tag/v0.2.0",                   // foreign owner
        "https://github.com/comdevx/other/releases/tag/v0.2.0",                  // foreign repo
        "https://github.com/comdevx/bumpbar-evil/releases/tag/v0.2.0",           // repo name prefix trick
        "https://github.com/comdevx/bumpbar/issues/1",                           // not a release page
        "http://github.com/comdevx/bumpbar/releases/tag/v0.2.0",                 // plain http
        "file:///etc/passwd",
        "javascript:alert(1)",
        "https://github.com/comdevx/bumpbar/releases/../../evil/repo",          // dot segments leave the repo
        "https://github.com/comdevx/bumpbar/releases/%2E%2E/%2E%2E/evil/repo",  // encoded dot segments
    ])
    func untrustedPageURLIsRejected(url: String) {
        #expect(ReleaseCheck.parse(releaseJSON(url: url)) == nil)
    }
}

@Suite("Release version compare")
struct ReleaseCompareTests {
    @Test(arguments: [
        ("0.1.0", "0.2.0", true), ("0.9.0", "0.10.0", true), ("0.1.0", "v0.2.0", true), ("v0.1.0", "0.1.1", true),
        ("0.1.0", "1.0.0", true), ("0.2", "0.2.1", true), ("0.1.0", "0.1.0.1", true),
        ("0.2.0", "0.2.0", false), ("0.2", "0.2.0", false), ("0.2.0", "0.2", false), ("v0.2.0", "0.2.0", false),
        ("0.2.0", "0.1.0", false), ("0.10.0", "0.9.0", false), ("1.0.0", "0.99.99", false),
        ("0.1.0", "latest", false), ("abc", "0.2.0", false), ("0.1.0", "", false), ("", "", false), ("x", "y", false),
    ])
    func strictNewer(current: String, latest: String, expected: Bool) {
        #expect(VersionPolicy.isNewerRelease(current: current, latest: latest) == expected)
    }

    @Test func existingUpdateAvailableSemanticsAreUntouched() {
        #expect(VersionPolicy.isUpdateAvailable(current: "x", latest: "y"))
    }
}

/// Answers every request of a session with a canned response and records the request.
private final class CannedProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = Data()
    nonisolated(unsafe) static var fail = false
    nonisolated(unsafe) static var seen: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        if Self.fail { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let r = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite("GitHub release fetcher", .serialized)
struct ReleaseFetcherTests {
    private func fetcher() -> GitHubReleaseFetcher {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [CannedProtocol.self]
        return GitHubReleaseFetcher(session: URLSession(configuration: c))
    }

    @Test func sendsTheDocumentedRequestAndParses() async {
        CannedProtocol.status = 200; CannedProtocol.fail = false; CannedProtocol.seen = []
        CannedProtocol.body = releaseJSON()
        let r = await fetcher().fetchLatest()
        #expect(r?.version == "0.2.0")
        let req = CannedProtocol.seen.last
        #expect(req?.url?.absoluteString == "https://api.github.com/repos/comdevx/bumpbar/releases/latest")
        #expect(req?.httpMethod == "GET")
        #expect(req?.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(req?.value(forHTTPHeaderField: "User-Agent") == "Bumpbar/\(version)")
    }

    @Test func nonOKStatusIsNil() async {
        CannedProtocol.fail = false; CannedProtocol.body = releaseJSON()
        for code in [404, 403, 500, 304] {
            CannedProtocol.status = code
            #expect(await fetcher().fetchLatest() == nil, "status \(code)")
        }
    }

    @Test func transportErrorIsNil() async {
        CannedProtocol.status = 200; CannedProtocol.fail = true
        #expect(await fetcher().fetchLatest() == nil)
        CannedProtocol.fail = false
    }
}

/// Real GitHub API, read-only. Run with `BUMPBAR_INTEGRATION=1`.
@Suite("Release fetcher (real GitHub)", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["BUMPBAR_INTEGRATION"] == "1"))
struct ReleaseFetcherIntegrationTests {
    @Test func realLatestReleaseParsesAndPassesValidation() async throws {
        let release = try #require(await GitHubReleaseFetcher().fetchLatest(), "GitHub returned no usable release")
        #expect(VersionPolicy.components(release.version) != nil, "unparsable version \(release.version)")
        #expect(ReleaseCheck.isTrustedPageURL(release.pageURL))
        #expect(release.pageURL.absoluteString.contains("v\(release.version)"))
    }
}
