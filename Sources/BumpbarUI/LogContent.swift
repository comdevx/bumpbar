import Foundation
import BumpbarCore

public struct LogLine: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable { case plain, command, error }
    public let id: Int
    public let text: String
    public let kind: Kind
    public init(id: Int, text: String, kind: Kind) { self.id = id; self.text = text; self.kind = kind }
}

/// What the log window shows: header fields plus the output, parsed from one per-item log file.
public struct LogContent: Equatable, Sendable {
    public var title: String
    public var source: String
    public var command: String
    public var started: String
    public var result: String
    public var isFailure: Bool
    public var lines: [LogLine]
    public var itemID: String?
    public var logPath: String?

    public init(title: String, source: String, command: String, started: String, result: String, isFailure: Bool,
                lines: [LogLine], itemID: String? = nil, logPath: String? = nil) {
        self.title = title; self.source = source; self.command = command; self.started = started
        self.result = result; self.isFailure = isFailure; self.lines = lines; self.itemID = itemID; self.logPath = logPath
    }

    public var fullText: String { lines.map(\.text).joined(separator: "\n") }

    /// Lines after the filter box and the "Errors only" toggle.
    public func visibleLines(filter: String, errorsOnly: Bool) -> [LogLine] {
        lines.filter { line in
            if errorsOnly && line.kind != .error { return false }
            if !filter.isEmpty && !line.text.localizedCaseInsensitiveContains(filter) { return false }
            return true
        }
    }

    public var firstErrorID: Int? { lines.first { $0.kind == .error }?.id }
}

public enum LogParser {
    /// Parses a file written by core `ItemLog.write`. Returns nil when it is not a Bumpbar log.
    public static func parse(_ text: String, itemID: String? = nil, path: String? = nil, modified: Date? = nil) -> LogContent? {
        let all = text.components(separatedBy: "\n")
        guard all.first == "Bumpbar update log" else { return nil }
        var header: [String: String] = [:]
        var index = 1
        while index < all.count, !all[index].isEmpty {
            if let colon = all[index].firstIndex(of: ":") {
                let key = String(all[index][..<colon])
                let value = all[index][all[index].index(after: colon)...].trimmingCharacters(in: .whitespaces)
                header[key] = value
            }
            index += 1
        }
        var stdout: [String] = [], stderr: [String] = []
        var section = 0
        for raw in all[min(index, all.count)...] {
            if raw == "--- stdout ---" { section = 1; continue }
            if raw == "--- stderr ---" { section = 2; continue }
            if section == 1 { stdout.append(raw) } else if section == 2 { stderr.append(raw) }
        }
        while stdout.last == "" { stdout.removeLast() }
        while stderr.last == "" { stderr.removeLast() }

        let command = header["Command"] ?? ""
        var lines: [LogLine] = [LogLine(id: 0, text: "$ \(command)", kind: .command)]
        for l in stdout { lines.append(LogLine(id: lines.count, text: l, kind: .plain)) }
        for l in stderr { lines.append(LogLine(id: lines.count, text: l, kind: isErrorLine(l) ? .error : .plain)) }

        let rawResult = header["Result"] ?? ""
        let exit = header["Exit code"].flatMap { $0 == "-" ? nil : $0 }
        let lower = rawResult.lowercased()
        let failed = lower.hasPrefix("failed")
        var result = rawResult
        var verb = lower.hasPrefix("done") ? "done" : (lower.hasPrefix("skipped") ? "skipped" : (failed ? "failed" : (lower.hasPrefix("warning") ? "finished with a warning" : lower)))
        if failed {
            result = exit.map { "Failed, exit code \($0)" } ?? rawResult
            if exit == nil, rawResult.count > "Failed".count { result = rawResult.replacingOccurrences(of: "Failed: ", with: "Failed, ") }
        }
        if rawResult == "running" { verb = "running"; result = "Running" }

        let itemName = (header["Item"] ?? "").components(separatedBy: " (").first ?? ""
        let sourceDisplay = header["Source"].flatMap { UpdateSource(rawValue: $0)?.group.title } ?? header["Source"] ?? ""
        let started = formatStarted(header["Started"], end: modified)
        return LogContent(title: "\(itemName): update \(verb)", source: sourceDisplay, command: command, started: started,
                          result: result, isFailure: failed, lines: lines, itemID: itemID, logPath: path)
    }

    static func isErrorLine(_ line: String) -> Bool {
        let l = line.lowercased()
        return l.contains("error") || l.contains("err!") || l.contains("fatal") || l.contains("denied") || l.contains("failed")
    }

    static func formatStarted(_ iso: String?, end: Date?) -> String {
        guard let iso, let date = ISO8601DateFormatter().date(from: iso) else { return iso ?? "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var s = f.string(from: date)
        if let end, end >= date { s += String(format: " · %.1f s", end.timeIntervalSince(date)) }
        return s
    }
}
