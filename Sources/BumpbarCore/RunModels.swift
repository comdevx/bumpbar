import Foundation

/// Where one item stands during (or after) a run.
public enum ItemStatus: Codable, Equatable, Sendable {
    case queued
    case updating
    case done
    /// `exitCode` is nil when the command never ran or was killed by the timeout.
    case failed(exitCode: Int32?, message: String?)
    case skipped(reason: String)
    case warning(message: String)
    case interrupted

    public var isFinal: Bool {
        switch self {
        case .queued, .updating: false
        default: true
        }
    }
}

public struct ItemRunState: Codable, Equatable, Sendable, Identifiable {
    public var id: String { item.id }
    public let item: UpdateItem
    public var status: ItemStatus
    /// Installer notes such as "The install requires logging out now."
    public var note: String?
    public var logPath: String?

    public init(item: UpdateItem, status: ItemStatus = .queued, note: String? = nil, logPath: String? = nil) {
        self.item = item
        self.status = status
        self.note = note
        self.logPath = logPath
    }
}

public struct RunSummary: Equatable, Sendable {
    public let items: [ItemRunState]
    /// "Stop after current" ended the run early.
    public let stopped: Bool

    public init(items: [ItemRunState], stopped: Bool) {
        self.items = items
        self.stopped = stopped
    }
}

public enum RunEvent: Sendable, Equatable {
    case runStarted([ItemRunState])
    case itemChanged(ItemRunState)
    case runFinished(RunSummary)
}

/// Output analysis shared by the runner and its tests.
public enum OutputAnalysis {
    public static let appStoreUnreachableMessage = "App Store unreachable - check VPN or connection"

    /// `mas` network failures (VPN/TLS): see task 1 findings.
    public static func isAppStoreUnreachable(_ text: String) -> Bool {
        text.contains("NSURLErrorDomain") || text.contains("-1200") || text.contains("No bag entry")
    }

    /// Installer lines that need the user's attention ("requires logging out", "requires restart").
    public static func installerNote(in text: String) -> String? {
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let lower = line.lowercased()
            if lower.contains("requires logging out") || lower.contains("requires restart") || lower.contains("requires a restart") {
                return String(line.prefix(300))
            }
        }
        return nil
    }
}
