import Foundation
import BumpbarCore

public struct LogLine: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable { case plain, command, error }
    public let id: Int
    public let text: String
    public let kind: Kind
    public init(id: Int, text: String, kind: Kind) { self.id = id; self.text = text; self.kind = kind }
}

/// How the logged attempt ended; drives the result color, the title and which footer the log window shows.
public enum LogOutcome: Equatable, Sendable { case running, done, warning, failed, skipped, other }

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
    public var outcome: LogOutcome

    public init(title: String, source: String, command: String, started: String, result: String, isFailure: Bool,
                lines: [LogLine], itemID: String? = nil, logPath: String? = nil, outcome: LogOutcome? = nil) {
        self.title = title; self.source = source; self.command = command; self.started = started
        self.result = result; self.isFailure = isFailure; self.lines = lines; self.itemID = itemID; self.logPath = logPath
        self.outcome = outcome ?? (isFailure ? .failed : .other)
    }

    /// Short form of the result for the "Previous attempt: ..." note, e.g. "Warning (timed out)", "Failed (exit 243)".
    public var shortResult: String {
        let base: String
        switch outcome {
        case .running: return "Running"
        case .done: return "Done"
        case .skipped: return "Skipped"
        case .warning: base = "Warning"
        case .failed: base = "Failed"
        case .other: return result.split(whereSeparator: { ":,".contains($0) }).first.map(String.init) ?? result
        }
        let lower = result.lowercased()
        let reason: String?
        if let r = lower.range(of: "exit code "), case let digits = lower[r.upperBound...].prefix(while: \.isNumber), !digits.isEmpty {
            reason = "exit \(digits)"
        } else if lower.contains("timed out") { reason = "timed out" }
        else if lower.contains("not found") { reason = "tool not found" }
        else if lower.contains("outdated") { reason = "still outdated" }
        else if lower.contains("multiple copies") { reason = "multiple copies" }
        else if lower.contains("unreachable") { reason = "App Store unreachable" }
        else { reason = nil }
        return reason.map { "\(base) (\($0))" } ?? base
    }

    /// The window the moment Retry is pressed, before the new attempt's log file exists: same item, running.
    public func startingRetry(at date: Date = Date()) -> LogContent {
        var c = self
        let name = title.components(separatedBy: ": ").first ?? title
        c.title = "\(name): updating"
        c.started = LogParser.formatStarted(ISO8601DateFormatter().string(from: date), end: nil) + " · running"
        c.result = "Updating…"; c.isFailure = false; c.outcome = .running
        c.lines = Array(lines.prefix(1)); c.logPath = nil
        return c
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
        var verb = lower.hasPrefix("done") ? "updated" : (lower.hasPrefix("skipped") ? "update skipped" : (failed ? "update failed" : (lower.hasPrefix("warning") ? "update warning" : "update \(lower)")))
        let outcome: LogOutcome = lower.hasPrefix("done") ? .done : lower.hasPrefix("skipped") ? .skipped : failed ? .failed
            : lower.hasPrefix("warning") ? .warning : rawResult == "running" ? .running : .other
        if failed {
            result = exit.map { "Failed, exit code \($0)" } ?? rawResult
            if exit == nil, rawResult.count > "Failed".count { result = rawResult.replacingOccurrences(of: "Failed: ", with: "Failed, ") }
        }
        if rawResult == "running" { verb = "updating"; result = "Updating…" }

        let itemName = (header["Item"] ?? "").components(separatedBy: " (").first ?? ""
        let sourceDisplay = header["Source"].flatMap { UpdateSource(rawValue: $0)?.group.title } ?? header["Source"] ?? ""
        let started = outcome == .running ? formatStarted(header["Started"], end: nil) + " · running" : formatStarted(header["Started"], end: modified)
        return LogContent(title: "\(itemName): \(verb)", source: sourceDisplay, command: command, started: started,
                          result: result, isFailure: failed, lines: lines, itemID: itemID, logPath: path, outcome: outcome)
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
