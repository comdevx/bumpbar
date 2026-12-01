import Foundation

/// Severity of an advisory. Only `high` and `critical` ever earn the SECURITY badge (D-014).
public enum AdvisorySeverity: String, Codable, Comparable, CaseIterable, Sendable {
    case low, moderate, high, critical

    private var rank: Int {
        switch self { case .low: 0; case .moderate: 1; case .high: 2; case .critical: 3 }
    }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }

    /// Maps the words used by the npm registry, GitHub, NVD and PyPI. GitHub says `medium`, npm `moderate`.
    /// Anything else (`info`, `none`, `unknown`, garbage) is nil: no badge.
    public static func parse(_ raw: String?) -> AdvisorySeverity? {
        switch raw?.lowercased() {
        case "low": .low
        case "moderate", "medium": .moderate
        case "high": .high
        case "critical": .critical
        default: nil
        }
    }

    /// The only severities that earn the badge and the notification.
    public var earnsBadge: Bool { self >= .high }
}

/// Validation of advisory ids and the links built from them. A link is NEVER taken from a payload: only a
/// validated id picks one of the fixed hosts below.
public enum AdvisoryID {
    public enum Kind: Int, Sendable { case cve = 0, ghsa = 1, pysec = 2 }

    /// GitHub's GHSA alphabet.
    private static let ghsaAlphabet: Set<UInt8> = Set("23456789cfghjmpqrvwx".utf8)

    private static func isDigits(_ bytes: ArraySlice<UInt8>, minCount: Int, maxCount: Int = 12) -> Bool {
        bytes.count >= minCount && bytes.count <= maxCount && bytes.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    /// `GHSA-xxxx-xxxx-xxxx`, `CVE-YYYY-NNNN+`, `PYSEC-YYYY-N+`; exact ASCII, no whitespace, no case folding.
    public static func kind(of id: String) -> Kind? {
        let bytes = Array(id.utf8)
        let parts = bytes.split(separator: UInt8(ascii: "-"), omittingEmptySubsequences: false)
        switch parts.first.map({ String(decoding: $0, as: UTF8.self) }) {
        case "GHSA":
            guard parts.count == 4, parts[1...].allSatisfy({ $0.count == 4 && $0.allSatisfy(ghsaAlphabet.contains) }) else { return nil }
            return .ghsa
        case "CVE":
            guard parts.count == 3, isDigits(parts[1], minCount: 4, maxCount: 4), isDigits(parts[2], minCount: 4) else { return nil }
            return .cve
        case "PYSEC":
            guard parts.count == 3, isDigits(parts[1], minCount: 4, maxCount: 4), isDigits(parts[2], minCount: 1) else { return nil }
            return .pysec
        default:
            return nil
        }
    }

    public static func isValid(_ id: String) -> Bool { kind(of: id) != nil }

    /// The page for a validated id; nil for anything else.
    public static func url(for id: String) -> URL? {
        switch kind(of: id) {
        case .ghsa: URL(string: "https://github.com/advisories/\(id)")
        case .cve: URL(string: "https://nvd.nist.gov/vuln/detail/\(id)")
        case .pysec: URL(string: "https://osv.dev/vulnerability/\(id)")
        case nil: nil
        }
    }

    /// The GHSA id in the last path component of a `https://github.com/advisories/GHSA-...` style URL. Only the id
    /// is taken; the URL itself is discarded.
    public static func ghsa(fromURL string: String?) -> String? {
        guard let string, let url = URL(string: string), url.scheme == "https", url.host == "github.com" else { return nil }
        let last = url.lastPathComponent
        return kind(of: last) == .ghsa ? last : nil
    }
}

/// One published vulnerability that the offered version fixes. Only advisories that earn the badge are kept on an item.
public struct SecurityAdvisory: Codable, Hashable, Sendable {
    private enum CodingKeys: String, CodingKey { case id, ids, severity, summary }

    /// The id shown to the owner: CVE if present, else GHSA, else PYSEC.
    public let id: String
    /// Every known valid id of the same vulnerability (primary first); used to dedupe aliases and for the notified set.
    public let ids: [String]
    public let severity: AdvisorySeverity
    /// Plain text only (sanitised, capped). Never interpret it as Markdown.
    public let summary: String

    public static let summaryLimit = 300

    /// nil when no id is valid (no link could be built, so the advisory is dropped).
    public init?(ids candidates: [String], severity: AdvisorySeverity, summary: String) {
        var seen = Set<String>()
        let valid = candidates.filter { AdvisoryID.isValid($0) && seen.insert($0).inserted }
        // CVE first, then GHSA, then PYSEC; stable inside a kind.
        let ordered = valid.enumerated().sorted {
            let a = AdvisoryID.kind(of: $0.element)!.rawValue, b = AdvisoryID.kind(of: $1.element)!.rawValue
            return a != b ? a < b : $0.offset < $1.offset
        }.map(\.element)
        guard let primary = ordered.first else { return nil }
        id = primary
        ids = ordered
        self.severity = severity
        self.summary = Self.sanitize(summary)
    }

    /// A stored advisory is untrusted input (the file can be edited): ids are re-validated and the summary is
    /// re-sanitised exactly like a fresh one; with no valid id left decoding throws.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let ids = try c.decodeIfPresent([String].self, forKey: .ids) ?? []
        let single = try c.decodeIfPresent(String.self, forKey: .id).map { [$0] } ?? []
        let severity = try c.decode(AdvisorySeverity.self, forKey: .severity)
        let summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        guard let advisory = SecurityAdvisory(ids: ids + single, severity: severity, summary: summary) else {
            throw DecodingError.dataCorruptedError(forKey: .ids, in: c, debugDescription: "no valid advisory id")
        }
        self = advisory
    }

    /// Link to the advisory, built from the validated id only.
    public var url: URL? { AdvisoryID.url(for: id) }

    /// Control, format (bidi overrides, zero width) and separator characters removed, whitespace collapsed,
    /// capped at `summaryLimit` characters.
    public static func sanitize(_ raw: String) -> String {
        var out = ""
        var pendingSpace = false
        for scalar in raw.unicodeScalars {
            if scalar == "\n" || scalar == "\r" || scalar == "\t" || scalar.properties.isWhitespace {
                pendingSpace = true
                continue
            }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned:
                continue
            default:
                break
            }
            if pendingSpace && !out.isEmpty { out.append(" ") }
            pendingSpace = false
            out.unicodeScalars.append(scalar)
        }
        guard out.count > summaryLimit else { return out }
        return String(out.prefix(summaryLimit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Merges advisories of the same vulnerability (any shared id, e.g. GHSA + PYSEC + CVE): ids united, highest
    /// severity kept, first summary kept. Result sorted by severity (highest first), then id.
    public static func deduplicated(_ advisories: [SecurityAdvisory]) -> [SecurityAdvisory] {
        var merged = advisories
        var changed = true
        // A merge can bridge two earlier entries (A~B joined later by C): repeat until nothing overlaps.
        while changed {
            changed = false
            outer: for i in merged.indices {
                for j in merged.indices where j > i && !Set(merged[i].ids).isDisjoint(with: merged[j].ids) {
                    let a = merged[i], b = merged[j]
                    merged[i] = SecurityAdvisory(ids: a.ids + b.ids, severity: max(a.severity, b.severity), summary: a.summary)!
                    merged.remove(at: j)
                    changed = true
                    break outer
                }
            }
        }
        return merged.sorted { $0.severity != $1.severity ? $0.severity > $1.severity : $0.id < $1.id }
    }

    /// Where a macOS security-only release is explained.
    public static let appleSecurityReleasesURL = URL(string: "https://support.apple.com/en-us/100100")!
}

/// Decodes one list element, turning a bad one into nil so it can be dropped without losing the item.
struct LossyAdvisory: Decodable {
    let value: SecurityAdvisory?
    init(from decoder: Decoder) throws { value = try? SecurityAdvisory(from: decoder) }
}
