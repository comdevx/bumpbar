import Foundation

public struct ParseError: Error, LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Parsers return items for every well-formed entry; name validation happens in `SourceChecker`
/// (and again in the command builder), so a hostile name becomes an issue, not a command.
public enum NpmParser {
    /// `npm outdated -g --json` and `pnpm outdated -g --format json`: object keyed by package name.
    /// Uses `latest`, never `wanted`. Major bumps are notify only.
    public static func parse(_ json: String, source: UpdateSource) throws -> [UpdateItem] {
        precondition(source == .npm || source == .pnpm)
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [] }
        guard let obj = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any] else {
            throw ParseError("\(source.rawValue): output is not a JSON object")
        }
        var items: [UpdateItem] = []
        for name in obj.keys.sorted() {
            guard let entry = obj[name] as? [String: Any],
                  let current = entry["current"] as? String,
                  let latest = entry["latest"] as? String,
                  VersionPolicy.isUpdateAvailable(current: current, latest: latest) else { continue }
            let major = VersionPolicy.isMajorBump(from: current, to: latest)
            items.append(UpdateItem(
                source: source, name: name, currentVersion: current, latestVersion: latest,
                notifyOnly: major ? .major : nil))
        }
        return items
    }
}

public enum RustupParser {
    /// Lines look like
    /// `stable-aarch64-apple-darwin - update available: 1.94.0 (hash date) -> 1.100.0 (hash date)`
    /// `rustup - update available : 1.29.0 -> 1.29.3` ("Update available" in older rustup).
    /// "Up to date" lines produce nothing.
    public static func parse(_ text: String) -> [UpdateItem] {
        var items: [UpdateItem] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            guard let dash = line.range(of: " - ") else { continue }
            let subject = String(line[line.startIndex..<dash.lowerBound])
            let rest = String(line[dash.upperBound...])
            guard rest.lowercased().hasPrefix("update available"),
                  let colon = rest.firstIndex(of: ":"),
                  let arrow = rest.range(of: "->") else { continue }
            let current = firstToken(String(rest[rest.index(after: colon)..<arrow.lowerBound]))
            let latest = firstToken(String(rest[arrow.upperBound...]))
            guard !subject.isEmpty, !subject.contains(" "), let current, let latest else { continue }
            items.append(UpdateItem(
                source: .rustup, name: subject,
                displayName: subject == "rustup" ? "rustup" : "Rust \(subject)",
                currentVersion: current, latestVersion: latest))
        }
        return items
    }

    private static func firstToken(_ s: String) -> String? {
        s.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init)
    }
}

public enum UvParser {
    public struct Tool: Equatable, Sendable {
        public let name: String
        public let version: String
    }

    /// `uv tool list`: `name vX.Y.Z` lines, each followed by indented-less `- executable` lines.
    public static func parseList(_ text: String) -> [Tool] {
        var tools: [Tool] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            if line.hasPrefix("-") || line.hasPrefix(" ") || line.hasPrefix("\t") { continue }
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2, parts[1].hasPrefix("v"), parts[1].count > 1 else { continue }
            tools.append(Tool(name: String(parts[0]), version: String(parts[1].dropFirst())))
        }
        return tools
    }

    /// PyPI JSON API: `info.version`.
    public static func parsePyPILatest(_ json: String) throws -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let info = obj["info"] as? [String: Any],
              let v = info["version"] as? String, !v.isEmpty else {
            throw ParseError("PyPI response has no info.version")
        }
        return v
    }
}

public enum MasParser {
    /// `mas outdated --json` (mas 7): JSON Lines, one object per app. Non-JSON lines (warnings) are skipped.
    /// A top-level array is accepted too.
    public static func parse(_ text: String) throws -> [UpdateItem] {
        var objects: [[String: Any]] = []
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["),
           let arr = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [[String: Any]] {
            objects = arr
        } else {
            for raw in text.split(whereSeparator: \.isNewline) {
                let line = String(raw).trimmingCharacters(in: .whitespaces)
                guard line.hasPrefix("{") else { continue }
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                    throw ParseError("mas: malformed JSON line")
                }
                objects.append(obj)
            }
        }
        return objects.compactMap { obj in
            let id: String
            if let n = obj["adamID"] as? Int { id = String(n) }
            else if let s = obj["adamID"] as? String { id = s }
            else { return nil }
            guard let newVersion = obj["newVersion"] as? String else { return nil }
            let name = (obj["name"] as? String) ?? id
            return UpdateItem(
                source: .appStore, name: id, displayName: name,
                currentVersion: obj["version"] as? String, latestVersion: newVersion, needsPassword: true)
        }
    }
}

public enum SoftwareUpdateParser {
    /// `softwareupdate -l`. Every item is notify only (macOS); `Action: restart` is carried as a flag.
    public static func parse(_ text: String) -> [UpdateItem] {
        var items: [UpdateItem] = []
        var label: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("* Label:") {
                label = String(line.dropFirst("* Label:".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Title:"), let label {
                let fields = parseFields(line)
                let title = fields["Title"] ?? label
                items.append(UpdateItem(
                    source: .macOS, name: label, displayName: title,
                    currentVersion: nil, latestVersion: fields["Version"] ?? "",
                    needsPassword: false, notifyOnly: .macOS,
                    restartRequired: (fields["Action"] ?? "").lowercased() == "restart",
                    securityOnlyRelease: isSecurityOnly(label: label, title: title, version: fields["Version"])))
            }
        }
        return items
    }

    /// A security-only release: the label or title names a Background Security Improvement / Rapid Security
    /// Response, or the version (or the title's trailing version) carries a one-letter suffix like `26.6.1 (a)`.
    /// Unverified on a real release (none was pending when this was written); regular point releases never match.
    public static func isSecurityOnly(label: String, title: String, version: String?) -> Bool {
        for text in [label, title] {
            let t = text.lowercased()
            if t.contains("background security improvement") || t.contains("rapid security response") { return true }
        }
        let suffix = #"[0-9]+(?:\.[0-9]+)+ ?\([a-z]\)"#
        if let version, version.trimmingCharacters(in: .whitespaces).range(of: "^" + suffix + "$", options: .regularExpression) != nil { return true }
        return title.trimmingCharacters(in: .whitespaces).range(of: suffix + "$", options: .regularExpression) != nil
    }

    /// `Title: macOS Tahoe 26.7.3, Version: 26.7.3, Size: 3107325KiB, Recommended: YES, Action: restart,`
    static func parseFields(_ line: String) -> [String: String] {
        var out: [String: String] = [:]
        // Titles may contain commas only rarely; split on ", <Key>:" boundaries for known keys.
        let keys = ["Title", "Version", "Size", "Recommended", "Action"]
        var positions: [(String, Range<String.Index>)] = []
        for k in keys {
            let marker = (k == "Title" ? "" : ", ") + "\(k): "
            if let r = line.range(of: marker) { positions.append((k, r)) }
        }
        positions.sort { $0.1.lowerBound < $1.1.lowerBound }
        for (i, (key, range)) in positions.enumerated() {
            let end = i + 1 < positions.count ? positions[i + 1].1.lowerBound : line.endIndex
            var value = String(line[range.upperBound..<end]).trimmingCharacters(in: .whitespaces)
            if value.hasSuffix(",") { value.removeLast() }
            out[key] = value.trimmingCharacters(in: .whitespaces)
        }
        return out
    }
}

public enum HomebrewParser {
    public struct Outdated: Equatable, Sendable {
        public let name: String
        public let currentVersion: String
        public let latestVersion: String
        public let isCask: Bool
    }

    /// `brew outdated --json=v2`. Pinned formulae are skipped (brew will not upgrade them).
    public static func parseOutdated(_ json: String) throws -> [Outdated] {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw ParseError("brew outdated: output is not a JSON object")
        }
        var out: [Outdated] = []
        for (key, isCask) in [("formulae", false), ("casks", true)] {
            for entry in (obj[key] as? [[String: Any]]) ?? [] {
                guard let name = entry["name"] as? String,
                      let latest = entry["current_version"] as? String else { continue }
                if (entry["pinned"] as? Bool) == true { continue }
                let installed = (entry["installed_versions"] as? [String])?.last ?? ""
                out.append(Outdated(name: name, currentVersion: installed, latestVersion: latest, isCask: isCask))
            }
        }
        return out
    }

    public struct CaskInfo: Equatable, Sendable {
        public let token: String
        /// `pkg` artifact, or `installer` with `sudo: true`.
        public let needsPassword: Bool
        /// File names of `app` artifacts (the `target` when present, else the app name).
        public let appNames: [String]
    }

    /// `brew info --cask --json=v2 <token>`.
    public static func parseCaskInfo(_ json: String) throws -> CaskInfo {
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let casks = root["casks"] as? [[String: Any]], let cask = casks.first,
              let token = cask["token"] as? String else {
            throw ParseError("brew info --cask: unexpected JSON")
        }
        var needsPassword = false
        var apps: [String] = []
        for artifact in (cask["artifacts"] as? [[String: Any]]) ?? [] {
            if artifact["pkg"] != nil { needsPassword = true }
            if let installer = artifact["installer"], containsSudoTrue(installer) { needsPassword = true }
            if let app = artifact["app"] as? [Any] {
                let target = (artifact["target"] as? String).map { ($0 as NSString).lastPathComponent }
                for a in app {
                    if let s = a as? String { apps.append(target ?? (s as NSString).lastPathComponent) }
                }
            }
        }
        return CaskInfo(token: token, needsPassword: needsPassword, appNames: apps)
    }

    private static func containsSudoTrue(_ value: Any) -> Bool {
        if let d = value as? [String: Any] {
            if (d["sudo"] as? Bool) == true { return true }
            return d.values.contains(where: containsSudoTrue)
        }
        if let a = value as? [Any] { return a.contains(where: containsSudoTrue) }
        return false
    }
}
