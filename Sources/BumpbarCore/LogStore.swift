import Foundation

/// One log file per item per run, kept 30 days. The directory is injectable for tests.
public struct LogStore: Sendable {
    public let directory: URL
    public let retentionDays: Int
    private let now: @Sendable () -> Date

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Bumpbar", isDirectory: true)
    }

    public init(directory: URL = LogStore.defaultDirectory, retentionDays: Int = 30, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.retentionDays = retentionDays
        self.now = now
    }

    /// Deletes `*.log` files older than the retention period (by modification time). Returns what was removed.
    @discardableResult
    public func pruneOldLogs() -> [URL] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        let cutoff = now().addingTimeInterval(-Double(retentionDays) * 86_400)
        var removed: [URL] = []
        for url in files where url.pathExtension == "log" {
            guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
            if modified < cutoff, (try? fm.removeItem(at: url)) != nil { removed.append(url) }
        }
        return removed
    }

    /// Creates the file with a header whose result is "running".
    public func create(item: UpdateItem, commandLine: String, started: Date) -> ItemLog {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stamp = Self.fileStamp(started)
        let safe = String(item.id.map { $0.isLetter || $0.isNumber || "._-@+".contains($0) ? $0 : "_" })
        var url = directory.appendingPathComponent("\(stamp)-\(safe).log")
        var n = 2
        while fm.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(stamp)-\(safe)-\(n).log")
            n += 1
        }
        let log = ItemLog(url: url, item: item, commandLine: commandLine, started: started)
        log.write(result: "running", exitCode: nil, note: nil, stdout: "", stderr: "")
        return log
    }

    static func fileStamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date)
    }
}

public struct ItemLog: Sendable {
    public let url: URL
    let item: UpdateItem
    let commandLine: String
    let started: Date

    /// Rewrites the whole file: header (source, argv, start time, result, exit code) then the output.
    /// Only child output and our own messages reach this file; the broker never hands it a password.
    public func write(result: String, exitCode: Int32?, note: String?, stdout: String, stderr: String) {
        var text = """
        Bumpbar update log
        Source: \(item.source.rawValue)
        Item: \(item.displayName) (\(item.currentVersion ?? "?") -> \(item.latestVersion))
        Command: \(commandLine)
        Started: \(ISO8601DateFormatter().string(from: started))
        Result: \(result)
        Exit code: \(exitCode.map(String.init) ?? "-")

        """
        if let note { text += "Note: \(note)\n" }
        text += "\n--- stdout ---\n\(stdout)\n--- stderr ---\n\(stderr)\n"
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try? text.write(to: url, atomically: false, encoding: .utf8)
    }
}
