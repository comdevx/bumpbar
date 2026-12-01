import Foundation
import os

/// Pure rules of the security badge (D-014): version ranges, PEP 440 ordering and the badge rule.
public enum AdvisoryPolicy {
    static let log = Logger(subsystem: "com.local.bumpbar", category: "advisories")

    /// The badge rule. All four conditions must hold: the installed version is vulnerable, the offered version is
    /// not, the severity is HIGH or CRITICAL, and the advisory is not withdrawn.
    public static func earnsBadge(installedVulnerable: Bool, offeredVulnerable: Bool,
                                  severity: AdvisorySeverity?, withdrawn: Bool) -> Bool {
        installedVulnerable && !offeredVulnerable && (severity?.earnsBadge ?? false) && !withdrawn
    }

    /// npm `vulnerable_versions` range: does `version` fall inside? nil when the range or version is unparsable.
    public static func npmRangeContains(_ range: String, version: String) -> Bool? {
        guard let v = SemVer(version), let set = NpmRange(range) else { return nil }
        return set.contains(v)
    }

    /// PyPI / GitHub pip range (`< 2.20.0`, `>= 2.3.0, < 2.31.0`). nil when unparsable.
    public static func pypiRangeContains(_ range: String, version: String) -> Bool? {
        guard let v = PEP440Version(version), let set = PypiRange(range) else { return nil }
        return set.contains(v)
    }

    /// npm advisory: badge for installing `offered` over `installed`. Unparsable range or versions: no badge (logged).
    public static func npmEarnsBadge(range: String, installed: String, offered: String,
                                     severity: AdvisorySeverity?, withdrawn: Bool = false) -> Bool {
        guard let inside = npmRangeContains(range, version: installed),
              let offeredInside = npmRangeContains(range, version: offered) else {
            log.debug("npm range not usable: range=\(range, privacy: .public) installed=\(installed, privacy: .public) offered=\(offered, privacy: .public)")
            return false
        }
        return earnsBadge(installedVulnerable: inside, offeredVulnerable: offeredInside, severity: severity, withdrawn: withdrawn)
    }

    /// A pip advisory with one or more vulnerable ranges (all ranges of the advisory for this package). If any range
    /// cannot be parsed the advisory is not trusted at all: no badge (a half-read range list could hide a vulnerable
    /// offered version).
    public static func pypiEarnsBadge(ranges: [String], installed: String, offered: String,
                                      severity: AdvisorySeverity?, withdrawn: Bool = false) -> Bool {
        guard !ranges.isEmpty else { return false }
        var inside = false, offeredInside = false
        for r in ranges {
            guard let a = pypiRangeContains(r, version: installed), let b = pypiRangeContains(r, version: offered) else {
                log.debug("pypi range not usable: range=\(r, privacy: .public) installed=\(installed, privacy: .public) offered=\(offered, privacy: .public)")
                return false
            }
            inside = inside || a
            offeredInside = offeredInside || b
        }
        return earnsBadge(installedVulnerable: inside, offeredVulnerable: offeredInside, severity: severity, withdrawn: withdrawn)
    }

    /// PyPI per-version `vulnerabilities` entry (it only lists entries that already affect `installed`). `fixed_in` can
    /// list one fix per release branch (`2.7.5` for 2.7.x, `3.1.2` for 3.x), so "above some fix" is not enough.
    /// The offered version counts as fixed when
    ///   - it is at or above every `fixed_in` version (past all branches), or
    ///   - it is at or above a fix that is newer than the installed version and sits on that fix's own release branch
    ///     (same major.minor: `2.7.9` is fixed by `2.7.5`; `3.0.0` is NOT fixed by `2.7.5`, it may predate the 3.x fix).
    /// Anything else cannot be proven fixed: no badge.
    public static func pypiFixedEarnsBadge(fixedIn: [String], installed: String, offered: String,
                                           severity: AdvisorySeverity?, withdrawn: Bool = false) -> Bool {
        guard let inst = PEP440Version(installed), let off = PEP440Version(offered) else { return false }
        let fixes = fixedIn.compactMap(PEP440Version.init)
        let aboveAll = !fixes.isEmpty && fixes.allSatisfy { off >= $0 } && off > inst
        let onFixBranch = fixes.contains { $0 > inst && off >= $0 && off.branch == $0.branch }
        return earnsBadge(installedVulnerable: true, offeredVulnerable: !(aboveAll || onFixBranch), severity: severity, withdrawn: withdrawn)
    }
}

// MARK: - npm semver

struct SemVer: Comparable, Equatable {
    var parts: [Int]            // major, minor, patch
    var pre: [String]           // prerelease identifiers (empty = a release)

    init(parts: [Int], pre: [String]) { self.parts = parts; self.pre = pre }

    /// `1.2.3`, `v1.2.3`, `1.2.3-beta.1`, `1.2.3+build`; missing minor/patch count as 0.
    init?(_ raw: String) {
        var s = Substring(raw.trimmingCharacters(in: .whitespaces))
        if s.first == "v" || s.first == "=" { s = s.dropFirst() }
        if let plus = s.firstIndex(of: "+") { s = s[..<plus] }
        var preText: Substring?
        if let dash = s.firstIndex(of: "-") { preText = s[s.index(after: dash)...]; s = s[..<dash] }
        let nums = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(nums.count) else { return nil }
        var parts: [Int] = []
        for n in nums {
            guard !n.isEmpty, n.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let v = Int(n) else { return nil }
            parts.append(v)
        }
        while parts.count < 3 { parts.append(0) }
        self.parts = parts
        if let preText {
            let ids = preText.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !ids.isEmpty, ids.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 } }) else { return nil }
            pre = ids
        } else {
            pre = []
        }
    }

    static func < (a: SemVer, b: SemVer) -> Bool {
        if a.parts != b.parts { return a.parts.lexicographicallyPrecedes(b.parts) }
        if a.pre.isEmpty != b.pre.isEmpty { return !a.pre.isEmpty }     // 1.0.0-rc.1 < 1.0.0
        for (x, y) in zip(a.pre, b.pre) where x != y {
            switch (Int(x), Int(y)) {
            case let (i?, j?): return i < j
            case (_?, nil): return true                                  // numeric < alphanumeric
            case (nil, _?): return false
            default: return x < y
            }
        }
        return a.pre.count < b.pre.count
    }
}

/// `<2.0.0`, `>=4.0.0 <4.17.21`, `<=4.17.23`, `<1.0.0 || >=2.0.0 <2.1.0`, `*`, partial versions with node-semver
/// meaning (`<=1.2` = `<1.3.0-0`, `<1.2` = `<1.2.0-0`, `>1.2` = `>=1.3.0`, `>=1.2` = `>=1.2.0`, `1.2` = `>=1.2.0 <1.3.0-0`,
/// `1.x`, `1.2.x`, `*`). Caret and tilde ranges, hyphen ranges and anything else are unparsable (nil: no badge).
struct NpmRange {
    private let alternatives: [[Bound]]
    /// One primitive constraint.
    private struct Bound { let op: String; let version: SemVer }

    init?(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.count <= 500 else { return nil }
        var alts: [[Bound]] = []
        for part in text.components(separatedBy: "||") {
            var tokens = part.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            // "< 2.0.0": an operator alone is joined with the next token.
            var joined: [String] = []
            while !tokens.isEmpty {
                let t = tokens.removeFirst()
                if ["<", "<=", ">", ">=", "="].contains(t), !tokens.isEmpty { joined.append(t + tokens.removeFirst()) } else { joined.append(t) }
            }
            guard !joined.isEmpty else { return nil }
            var bounds: [Bound] = []
            for t in joined {
                guard let b = Self.bounds(of: t) else { return nil }
                bounds += b
            }
            alts.append(bounds)
        }
        alternatives = alts
    }

    private static func pre0(_ parts: [Int]) -> SemVer { SemVer(parts: parts, pre: ["0"]) }

    /// A comparator token as primitive constraints; [] = matches everything; nil = unparsable.
    private static func bounds(of token: String) -> [Bound]? {
        var op = ""
        for candidate in ["<=", ">=", "<", ">", "="] where token.hasPrefix(candidate) { op = candidate; break }
        var body = String(token.dropFirst(op.count))
        if body.hasPrefix("v") { body.removeFirst() }
        // A prerelease or build suffix is only allowed on a full `M.m.p` version.
        if body.contains("-") || body.contains("+") {
            let core = body.split(whereSeparator: { $0 == "-" || $0 == "+" }).first ?? ""
            guard core.split(separator: ".", omittingEmptySubsequences: false).count == 3, let v = SemVer(body) else { return nil }
            return exact(op, v, wildcard: false)
        }
        let pieces = body.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(pieces.count) else { return nil }
        // Leading numbers, then wildcards only.
        var nums: [Int] = []
        var sawWildcard = false
        for p in pieces {
            if ["x", "X", "*"].contains(p) { sawWildcard = true; continue }
            if sawWildcard { return nil }
            guard !p.isEmpty, p.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let n = Int(p) else { return nil }
            nums.append(n)
        }
        if nums.count == 3 { return exact(op, SemVer(parts: nums, pre: []), wildcard: false) }
        // Partial version (missing parts or wildcards).
        let padded = nums + Array(repeating: 0, count: 3 - nums.count)
        let n = nums.count
        func bump() -> [Int] { n == 0 ? [] : n == 1 ? [nums[0] + 1, 0, 0] : [nums[0], nums[1] + 1, 0] }
        switch op {
        case "<": return n == 0 ? [Bound(op: "<", version: pre0([0, 0, 0]))] : [Bound(op: "<", version: pre0(padded))]
        case "<=": return n == 0 ? [] : [Bound(op: "<", version: pre0(bump()))]
        case ">": return n == 0 ? [Bound(op: "<", version: pre0([0, 0, 0]))] : [Bound(op: ">=", version: SemVer(parts: bump(), pre: []))]
        case ">=": return n == 0 ? [] : [Bound(op: ">=", version: SemVer(parts: padded, pre: []))]
        default: return n == 0 ? [] : [Bound(op: ">=", version: SemVer(parts: padded, pre: [])), Bound(op: "<", version: pre0(bump()))]
        }
    }

    private static func exact(_ op: String, _ v: SemVer, wildcard: Bool) -> [Bound] { [Bound(op: op.isEmpty ? "=" : op, version: v)] }

    func contains(_ v: SemVer) -> Bool {
        alternatives.contains { bounds in
            bounds.allSatisfy { c in
                switch c.op {
                case "<": return v < c.version
                case "<=": return v <= c.version
                case ">": return v > c.version
                case ">=": return v >= c.version
                default: return v == c.version
                }
            }
        }
    }
}

// MARK: - PEP 440

struct PEP440Version: Comparable, Equatable {
    var epoch = 0
    var release: [Int]
    var pre: (kind: Int, number: Int)?      // a=0, b=1, rc=2
    var post: Int?
    var dev: Int?

    // Groups: 1 epoch, 2 release, 3 pre label, 4 pre number, 5 implicit post (`1.0-1`), 6 post label, 7 post number,
    // 8 dev marker, 9 dev number.
    private static let pattern: NSRegularExpression? = try? NSRegularExpression(pattern:
        #"^v?(?:([0-9]+)!)?([0-9]+(?:\.[0-9]+)*)(?:[-_.]?(alpha|a|beta|b|preview|pre|c|rc)[-_.]?([0-9]+)?)?(?:(?:-([0-9]+))|(?:[-_.]?(post|rev|r)[-_.]?([0-9]+)?))?(?:[-_.]?(dev)[-_.]?([0-9]+)?)?(?:\+[a-z0-9]+(?:[-_.][a-z0-9]+)*)?$"#)

    init?(_ raw: String) {
        let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard s.utf8.count <= 100, let re = Self.pattern else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
        if let e = group(1) { guard let v = Int(e) else { return nil }; epoch = v }
        var rel: [Int] = []
        for p in group(2)!.split(separator: ".") { guard let v = Int(p) else { return nil }; rel.append(v) }
        while rel.count > 1, rel.last == 0 { rel.removeLast() }
        release = rel
        if let label = group(3) {
            let kind: Int = switch label { case "a", "alpha": 0; case "b", "beta": 1; default: 2 }
            guard let n = group(4).map({ Int($0) }) ?? 0 else { return nil }
            pre = (kind, n)
        }
        if let n = group(5) {
            guard let v = Int(n) else { return nil }
            post = v
        } else if group(6) != nil {
            guard let v = group(7).map({ Int($0) }) ?? 0 else { return nil }
            post = v
        }
        if group(8) != nil {
            guard let v = group(9).map({ Int($0) }) ?? 0 else { return nil }
            dev = v
        }
    }

    /// Release branch: major.minor.
    var branch: [Int] { [release.first ?? 0, release.count > 1 ? release[1] : 0] }

    static func == (a: Self, b: Self) -> Bool { !(a < b) && !(b < a) }

    static func < (a: Self, b: Self) -> Bool {
        if a.epoch != b.epoch { return a.epoch < b.epoch }
        if a.release != b.release { return a.release.lexicographicallyPrecedes(b.release) }
        // pre: a dev-only release sorts before every prerelease, a final release after.
        func preKey(_ v: Self) -> (Int, Int, Int) {
            if let p = v.pre { return (1, p.kind, p.number) }
            if v.post == nil && v.dev != nil { return (0, 0, 0) }
            return (2, 0, 0)
        }
        let pa = preKey(a), pb = preKey(b)
        if pa != pb { return pa < pb }
        let postA = a.post ?? -1, postB = b.post ?? -1
        if postA != postB { return postA < postB }
        // dev: a dev release sorts before the same version without dev.
        let devA = a.dev ?? Int.max, devB = b.dev ?? Int.max
        return devA < devB
    }
}

/// `< 2.20.0`, `>= 2.3.0, < 2.31.0`, `<= 2.19.1`, `= 1.0`, `== 1.0`, `!= 1.1`. Unparsable: nil. Comma = AND.
struct PypiRange {
    private struct Spec { let op: String; let version: PEP440Version }
    private let specs: [Spec]

    init?(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.count <= 500 else { return nil }
        var out: [Spec] = []
        for piece in text.split(separator: ",", omittingEmptySubsequences: false) {
            let t = piece.trimmingCharacters(in: .whitespaces)
            var op = ""
            for candidate in ["===", "==", "!=", "<=", ">=", "<", ">", "="] where t.hasPrefix(candidate) { op = candidate; break }
            guard !op.isEmpty, let v = PEP440Version(t.dropFirst(op.count).trimmingCharacters(in: .whitespaces)) else { return nil }
            out.append(Spec(op: op, version: v))
        }
        specs = out
    }

    func contains(_ v: PEP440Version) -> Bool {
        specs.allSatisfy { s in
            switch s.op {
            case "<": v < s.version
            case "<=": v <= s.version
            case ">": v > s.version
            case ">=": v >= s.version
            case "!=": v != s.version
            default: v == s.version
            }
        }
    }
}
