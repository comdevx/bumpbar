import Foundation

/// One request of the advisory lookup. Names and versions reach a URL or body only after validation.
public enum AdvisoryEndpoint: Equatable, Sendable {
    /// `POST registry.npmjs.org/-/npm/v1/security/advisories/bulk`, body `{name: [installedVersion]}`.
    case npmBulk([String: [String]])
    /// `GET api.github.com/advisories?ecosystem=pip&affects=<name>@<version>&per_page=100`.
    case githubPip(name: String, version: String)
    /// `GET pypi.org/pypi/<name>/<version>/json` (field `vulnerabilities`).
    case pypiVersion(name: String, version: String)
    /// `GET services.nvd.nist.gov/rest/json/cves/2.0?cveId=<CVE>`.
    case nvd(cve: String)
}

public enum AdvisoryFetchError: Error, Equatable, Sendable {
    /// A name, version or id failed validation: nothing was sent.
    case invalidInput
    /// 403 / 429 (GitHub 60 requests per hour unauthenticated, NVD 5 per 30 s).
    case rateLimited
    case http(Int)
    case tooLarge
    case transport
}

public extension AdvisoryEndpoint {
    /// The request for this endpoint; throws `invalidInput` for anything that did not pass validation.
    func request() throws -> URLRequest {
        var request: URLRequest
        switch self {
        case .npmBulk(let body):
            guard !body.isEmpty, body.count <= 500 else { throw AdvisoryFetchError.invalidInput }
            for (name, versions) in body {
                guard NameValidator.isValidPackageName(name), !versions.isEmpty,
                      versions.allSatisfy(NameValidator.isValidVersion) else { throw AdvisoryFetchError.invalidInput }
            }
            guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { throw AdvisoryFetchError.invalidInput }
            request = URLRequest(url: URL(string: "https://registry.npmjs.org/-/npm/v1/security/advisories/bulk")!)
            request.httpMethod = "POST"
            request.httpBody = data
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        case .githubPip(let name, let version):
            guard Self.isSafeSegment(name, version) else { throw AdvisoryFetchError.invalidInput }
            var c = URLComponents()
            c.scheme = "https"; c.host = "api.github.com"; c.path = "/advisories"
            // `+` (local versions like 1.0+cu121) must be percent-encoded: in a query it would read as a space.
            c.percentEncodedQueryItems = [URLQueryItem(name: "ecosystem", value: "pip"),
                                          URLQueryItem(name: "affects", value: "\(Self.encode(name))@\(Self.encode(version))"),
                                          URLQueryItem(name: "per_page", value: "100")]
            guard let url = c.url else { throw AdvisoryFetchError.invalidInput }
            request = URLRequest(url: url)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        case .pypiVersion(let name, let version):
            guard Self.isSafeSegment(name, version) else { throw AdvisoryFetchError.invalidInput }
            var c = URLComponents()
            c.scheme = "https"; c.host = "pypi.org"
            c.percentEncodedPath = "/pypi/\(Self.encode(name))/\(Self.encode(version))/json"
            guard let url = c.url else { throw AdvisoryFetchError.invalidInput }
            request = URLRequest(url: url)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        case .nvd(let cve):
            guard AdvisoryID.kind(of: cve) == .cve else { throw AdvisoryFetchError.invalidInput }
            var c = URLComponents()
            c.scheme = "https"; c.host = "services.nvd.nist.gov"; c.path = "/rest/json/cves/2.0"
            c.queryItems = [URLQueryItem(name: "cveId", value: cve)]
            guard let url = c.url else { throw AdvisoryFetchError.invalidInput }
            request = URLRequest(url: url)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        }
        request.timeoutInterval = 15
        // Generic client name: no version, no user, no machine data.
        request.setValue("Bumpbar", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Valid PyPI name and version that are not dot segments (`.` / `..` would climb out of the URL path).
    private static func isSafeSegment(_ name: String, _ version: String) -> Bool {
        NameValidator.isValidPyPIName(name) && NameValidator.isValidVersion(version)
            && !name.allSatisfy({ $0 == "." }) && !version.allSatisfy({ $0 == "." })
    }

    private static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? ""
    }
}

/// The network port of the advisory lookup; tests pass stubs, the app model never talks to the network directly.
public protocol AdvisoryFetching: Sendable {
    /// The response body of a 200 answer. Throws `AdvisoryFetchError` on anything else (offline, timeout, 5xx,
    /// 403/429, body over the size cap).
    func fetch(_ endpoint: AdvisoryEndpoint) async throws -> Data
}

/// One request per call on an ephemeral session: no cookies, no cache, no credentials, only the installed name and
/// version leave the Mac.
public struct URLSessionAdvisoryFetcher: AdvisoryFetching {
    public static let maxResponseBytes = 2 * 1024 * 1024
    private let session: URLSession
    private let maxBytes: Int

    public init(session: URLSession? = nil, maxBytes: Int = URLSessionAdvisoryFetcher.maxResponseBytes) {
        self.maxBytes = maxBytes
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 20
            config.httpCookieStorage = nil
            config.urlCache = nil
            self.session = URLSession(configuration: config)
        }
    }

    public func fetch(_ endpoint: AdvisoryEndpoint) async throws -> Data {
        let request = try endpoint.request()
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw AdvisoryFetchError.transport }
            guard http.statusCode == 200 else {
                throw http.statusCode == 403 || http.statusCode == 429 ? AdvisoryFetchError.rateLimited : AdvisoryFetchError.http(http.statusCode)
            }
            if response.expectedContentLength > Int64(maxBytes) { throw AdvisoryFetchError.tooLarge }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > maxBytes { throw AdvisoryFetchError.tooLarge }
            }
            return data
        } catch let e as AdvisoryFetchError {
            throw e
        } catch {
            throw AdvisoryFetchError.transport
        }
    }
}

// MARK: - Payload parsers (untrusted input: every field is optional, ids are validated, links are never read)

public enum AdvisoryParsers {
    public static let maxAdvisoriesPerItem = 50

    public struct NpmAdvisory: Equatable, Sendable {
        public let ghsa: String?
        public let title: String
        public let severity: AdvisorySeverity?
        public let vulnerableVersions: String
    }

    /// Body of the npm bulk endpoint: `{name: [{id, url, title, severity, vulnerable_versions, ...}]}`.
    public static func parseNpmBulk(_ data: Data) -> [String: [NpmAdvisory]]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var out: [String: [NpmAdvisory]] = [:]
        for (name, value) in obj {
            guard let list = value as? [[String: Any]] else { continue }
            out[name] = list.prefix(maxAdvisoriesPerItem).compactMap { a in
                guard let range = a["vulnerable_versions"] as? String else { return nil }
                return NpmAdvisory(ghsa: AdvisoryID.ghsa(fromURL: a["url"] as? String),
                                   title: (a["title"] as? String) ?? "",
                                   severity: AdvisorySeverity.parse(a["severity"] as? String),
                                   vulnerableVersions: range)
            }
        }
        return out
    }

    public struct GitHubAdvisory: Equatable, Sendable {
        public let ghsa: String?
        public let cve: String?
        public let severity: AdvisorySeverity?
        public let summary: String
        public let withdrawn: Bool
        /// Vulnerable ranges per ecosystem and package name (as GitHub spells them).
        public let ranges: [(ecosystem: String, package: String, range: String)]

        public static func == (a: Self, b: Self) -> Bool {
            a.ghsa == b.ghsa && a.cve == b.cve && a.severity == b.severity && a.summary == b.summary && a.withdrawn == b.withdrawn
                && a.ranges.map { "\($0.ecosystem)|\($0.package)|\($0.range)" } == b.ranges.map { "\($0.ecosystem)|\($0.package)|\($0.range)" }
        }
    }

    /// Body of `GET /advisories`: a JSON array.
    public static func parseGitHub(_ data: Data) -> [GitHubAdvisory]? {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return arr.prefix(maxAdvisoriesPerItem).map { a in
            let vulns = (a["vulnerabilities"] as? [[String: Any]]) ?? []
            let ranges: [(ecosystem: String, package: String, range: String)] = vulns.compactMap { v in
                let package = v["package"] as? [String: Any]
                guard let eco = package?["ecosystem"] as? String, let pkg = package?["name"] as? String,
                      let range = v["vulnerable_version_range"] as? String else { return nil }
                return (eco, pkg, range)
            }
            let ghsa = (a["ghsa_id"] as? String).flatMap { AdvisoryID.kind(of: $0) == .ghsa ? $0 : nil }
            let cve = (a["cve_id"] as? String).flatMap { AdvisoryID.kind(of: $0) == .cve ? $0 : nil }
            return GitHubAdvisory(ghsa: ghsa, cve: cve, severity: AdvisorySeverity.parse(a["severity"] as? String),
                                  summary: (a["summary"] as? String) ?? "",
                                  withdrawn: (a["withdrawn_at"] as? String) != nil, ranges: ranges)
        }
    }

    public struct PyPIVulnerability: Equatable, Sendable {
        /// The entry's own id plus its aliases, valid ids only.
        public let ids: [String]
        public let fixedIn: [String]
        public let summary: String
        public let withdrawn: Bool
    }

    /// Body of `GET /pypi/<name>/<version>/json`: the `vulnerabilities` field.
    public static func parsePyPI(_ data: Data) -> [PyPIVulnerability]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let list = obj["vulnerabilities"] as? [[String: Any]] else { return [] }
        return list.prefix(maxAdvisoriesPerItem).map { v in
            let ids = ([v["id"] as? String].compactMap { $0 } + ((v["aliases"] as? [String]) ?? [])).filter(AdvisoryID.isValid)
            let summary = (v["summary"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (v["details"] as? String) ?? ""
            return PyPIVulnerability(ids: ids, fixedIn: (v["fixed_in"] as? [String]) ?? [], summary: summary,
                                     withdrawn: v["withdrawn"] is String)
        }
    }

    /// Severity of one CVE from NVD: newest CVSS metric first (v4.0, v3.1, v3.0). nil when absent or unknown.
    public static func parseNVDSeverity(_ data: Data) -> AdvisorySeverity? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cve = ((obj["vulnerabilities"] as? [[String: Any]])?.first)?["cve"] as? [String: Any],
              let metrics = cve["metrics"] as? [String: Any] else { return nil }
        for key in ["cvssMetricV40", "cvssMetricV31", "cvssMetricV30"] {
            for m in (metrics[key] as? [[String: Any]]) ?? [] {
                if let s = AdvisorySeverity.parse(((m["cvssData"] as? [String: Any])?["baseSeverity"]) as? String) { return s }
            }
        }
        return nil
    }
}
