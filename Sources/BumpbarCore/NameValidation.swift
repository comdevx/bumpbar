import Foundation

/// Gatekeeper for every string from tool output that may reach an argv.
/// Allowlist `^[A-Za-z0-9@/._+-]+$`, plus: must not start with `-` (would become a flag).
/// Implemented as a byte loop, not a regex, so a trailing newline cannot slip through `$`.
public enum NameValidator {
    private static let allowed: Set<UInt8> = {
        var s = Set<UInt8>()
        for r in [UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9")] {
            s.formUnion(r)
        }
        for c in "@/._+-".utf8 { s.insert(c) }
        return s
    }()

    public static func isValidPackageName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        guard let first = bytes.first, first != UInt8(ascii: "-") else { return false }
        return bytes.allSatisfy { allowed.contains($0) }
    }

    /// Versions placed after `name@`: same allowlist without `@` and `/`.
    public static func isValidVersion(_ version: String) -> Bool {
        isValidPackageName(version) && !version.contains("@") && !version.contains("/")
    }

    /// App Store adamID: ASCII digits only.
    public static func isValidAdamID(_ id: String) -> Bool {
        let bytes = Array(id.utf8)
        return !bytes.isEmpty && bytes.allSatisfy { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }
    }

    /// PyPI project names (also placed into a URL path).
    public static func isValidPyPIName(_ name: String) -> Bool {
        isValidPackageName(name) && !name.contains("/") && !name.contains("@") && !name.contains("+")
    }
}
