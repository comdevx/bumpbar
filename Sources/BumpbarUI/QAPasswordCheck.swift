import Foundation
import BumpbarCore

/// Owner-present QA hook. Active ONLY when the process was launched with `--qa-password-check`.
/// It queues one item whose command is `sudo -A -k /usr/bin/true`, runs it through the real broker and the real
/// password panel, then scans Bumpbar's own files for the typed password and writes a report (never the password).
public enum QAPasswordCheck {
    public static let argument = "--qa-password-check"

    public static func isRequested(_ arguments: [String]) -> Bool { arguments.contains(argument) }

    public static let item = UpdateItem(source: .homebrewCask, name: "qa-password-check", displayName: "QA password check",
                                        currentVersion: "1.0", latestVersion: "1.1", needsPassword: true)
    public static let command = UpdateCommand(executable: "/usr/bin/sudo", arguments: ["-A", "-k", "/usr/bin/true"])

    public static func commandBuilder(_ item: UpdateItem) throws -> UpdateCommand {
        guard item.id == Self.item.id else { throw UpdateCommandError.noUpdateCommand }
        return command
    }

    /// Files (recursively under `roots`) whose bytes contain `secret`. Empty secrets match nothing.
    public static func filesContaining(_ secret: [UInt8], under roots: [URL]) -> [URL] {
        guard !secret.isEmpty else { return [] }
        let needle = Data(secret)
        var hits: [URL] = []
        let fm = FileManager.default
        for root in roots {
            var files: [URL] = []
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) {
                    for case let u as URL in e where (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { files.append(u) }
                }
            } else { files = [root] }
            for f in files {
                if let data = try? Data(contentsOf: f), data.range(of: needle) != nil { hits.append(f) }
            }
        }
        return hits
    }

    public static var reportURL: URL { RunStateStore.defaultDirectory.appendingPathComponent("qa-password-check.txt") }

    public static func report(status: String, logPath: String?, promptCount: Int, typed: Bool, leaks: [URL], scanned: [URL]) -> String {
        var lines = [
            "Bumpbar QA password check",
            "Item status: \(status)",
            "Password panel shown: \(promptCount) time(s); a password was typed: \(typed ? "yes" : "no")",
            "Log file: \(logPath ?? "-")",
            "Scanned for the typed password: " + scanned.map(\.path).joined(separator: ", "),
            "Files containing the password: \(leaks.count)" + (leaks.isEmpty ? "" : " -> " + leaks.map(\.path).joined(separator: ", ")),
            "RESULT: " + (status == "done" && typed && leaks.isEmpty ? "PASS" : "FAIL"),
        ]
        lines.append("")
        return lines.joined(separator: "\n")
    }
}

/// Wraps the real prompter in QA mode: remembers a copy of the typed bytes in memory so the scan can look for them.
public final class CapturingPrompter: PasswordPrompter, @unchecked Sendable {
    private let inner: PasswordPrompter
    private let lock = NSLock()
    private var captured: [UInt8] = []
    private var prompts = 0

    public init(wrapping inner: PasswordPrompter) { self.inner = inner }

    public func promptForPassword(item: String, wrongPassword: Bool, attempt: Int) async -> [UInt8]? {
        lock.withLock { prompts += 1 }
        let result = await inner.promptForPassword(item: item, wrongPassword: wrongPassword, attempt: attempt)
        if let result { lock.withLock { captured = result } }
        return result
    }

    public func dismissPrompt() { inner.dismissPrompt() }

    public var promptCount: Int { lock.withLock { prompts } }
    public var lastTyped: [UInt8] { lock.withLock { captured } }
    public func zero() { lock.withLock { for i in captured.indices { captured[i] = 0 }; captured = [] } }
}
