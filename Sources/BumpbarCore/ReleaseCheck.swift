import Foundation

/// A published Bumpbar release as far as the update notice needs it.
public struct LatestRelease: Equatable, Sendable, Codable {
    /// Tag without the leading `v` / `V`.
    public let version: String
    /// Release page on github.com (validated: never an arbitrary URL from the network).
    public let pageURL: URL

    public init(version: String, pageURL: URL) {
        self.version = version
        self.pageURL = pageURL
    }
}

public enum ReleaseCheck {
    public static let apiURL = URL(string: "https://api.github.com/repos/comdevx/bumpbar/releases/latest")!
    static let pagePrefix = "https://github.com/comdevx/bumpbar/releases/"

    /// True only for `https://github.com/comdevx/bumpbar/releases/...` (exact scheme and host, no credentials, no port).
    public static func isTrustedPageURL(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host == "github.com", url.user == nil, url.password == nil, url.port == nil
        else { return false }
        // Dot segments (plain or percent-encoded) would let a browser resolve the page outside the repo.
        let lowered = url.absoluteString.lowercased()
        guard !url.pathComponents.contains(".."), !url.pathComponents.contains("."),
              !lowered.contains("%2e"), !lowered.contains("%2f") else { return false }
        return url.absoluteString.hasPrefix(pagePrefix)
    }

    /// Parses the body of `GET /repos/.../releases/latest`. nil for drafts, prereleases, missing fields,
    /// an empty tag or a page URL outside the Bumpbar releases on github.com.
    public static func parse(_ data: Data) -> LatestRelease? {
        struct Payload: Decodable {
            let tag_name: String?
            let html_url: String?
            let draft: Bool?
            let prerelease: Bool?
        }
        guard let p = try? JSONDecoder().decode(Payload.self, from: data),
              p.draft != true, p.prerelease != true,
              let tag = p.tag_name, let page = p.html_url, let url = URL(string: page),
              isTrustedPageURL(url)
        else { return nil }
        let version = String(tag.drop(while: { $0 == "v" || $0 == "V" }))
        guard !version.isEmpty else { return nil }
        return LatestRelease(version: version, pageURL: url)
    }
}

/// Source of the latest release; the app model never talks to the network directly.
public protocol ReleaseFetching: Sendable {
    /// nil on any failure (offline, timeout, non-200, unparsable, draft/prerelease).
    func fetchLatest() async -> LatestRelease?
}

/// One GET per call on an ephemeral session: no cookies, no cache, no credentials, no personal data.
public struct GitHubReleaseFetcher: ReleaseFetching {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 15
            self.session = URLSession(configuration: config)
        }
    }

    public func fetchLatest() async -> LatestRelease? {
        var request = URLRequest(url: ReleaseCheck.apiURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Bumpbar/\(version)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200
        else { return nil }
        return ReleaseCheck.parse(data)
    }
}
