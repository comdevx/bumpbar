import Foundation

public enum VersionPolicy {
    /// First numeric component of a version string (`v1.2`, `1.7.1_2`, `4.86.26110224`).
    public static func majorComponent(_ version: String) -> Int? {
        var digits = ""
        var started = false
        for ch in version.unicodeScalars {
            if ch.value >= 48 && ch.value <= 57 {
                digits.unicodeScalars.append(ch)
                started = true
            } else if started {
                break
            } else if ch == "v" || ch == "V" || ch == " " {
                continue
            } else {
                return nil
            }
        }
        return Int(digits)
    }

    /// Major bump = the first numeric component increases. Unparsable versions are not major.
    public static func isMajorBump(from current: String, to latest: String) -> Bool {
        guard let a = majorComponent(current), let b = majorComponent(latest) else { return false }
        return b > a
    }

    /// Numeric dotted components; nil when the first component is not numeric.
    static func components(_ version: String) -> [Int]? {
        guard majorComponent(version) != nil else { return nil }
        var out: [Int] = []
        let core = version.drop(while: { $0 == "v" || $0 == "V" })
        for part in core.split(whereSeparator: { $0 == "." || $0 == "_" || $0 == "-" || $0 == "+" }) {
            guard let n = Int(part) else { break }
            out.append(n)
        }
        return out.isEmpty ? nil : out
    }

    /// Strict "a newer release exists": both versions parse to numeric components and `latest` is greater
    /// component-wise (0.10.0 > 0.9.0, a missing component counts as 0). Unparsable or equal/older: false.
    public static func isNewerRelease(current: String, latest: String) -> Bool {
        guard let a = components(current), let b = components(latest) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return y > x }
        }
        return false
    }

    /// True when `latest` is not older than or equal to `current`. Unparsable: any difference counts.
    public static func isUpdateAvailable(current: String, latest: String) -> Bool {
        guard current != latest else { return false }
        guard let a = components(current), let b = components(latest) else { return true }
        let n = max(a.count, b.count)
        for i in 0..<n {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return y > x }
        }
        return false
    }
}
