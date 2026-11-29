import Foundation

public let version = "0.2.1"

/// Fine-grained source of one update item.
public enum UpdateSource: String, CaseIterable, Codable, Sendable {
    case homebrewFormula, homebrewCask, appStore, npm, pnpm, rustup, uv, macOS

    public var group: UpdateGroup {
        switch self {
        case .homebrewFormula, .homebrewCask: .homebrew
        case .appStore: .appStore
        case .npm: .npm
        case .pnpm: .pnpm
        case .rustup, .uv: .rustUv
        case .macOS: .macOS
        }
    }
}

/// Display and run-order group. Raw value is the run order.
public enum UpdateGroup: Int, CaseIterable, Comparable, Codable, Sendable {
    case homebrew, appStore, npm, pnpm, rustUv, macOS

    public static func < (lhs: UpdateGroup, rhs: UpdateGroup) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A tool that is checked as one unit; it succeeds or fails as a whole.
public enum CheckTarget: String, CaseIterable, Codable, Sendable {
    case homebrew, appStore, npm, pnpm, rustup, uv, macOS
}

public enum NotifyReason: String, Codable, Sendable {
    case major
    case macOS
}

public struct UpdateItem: Identifiable, Codable, Hashable, Sendable {
    public var id: String { "\(source.rawValue):\(name)" }
    public let source: UpdateSource
    /// Identifier that reaches argv after validation: formula, cask token, npm name, adamID, toolchain, ...
    public let name: String
    public let displayName: String
    /// Nil when unknown (macOS updates).
    public let currentVersion: String?
    public let latestVersion: String
    public let needsPassword: Bool
    public let notifyOnly: NotifyReason?
    /// macOS only: the update carries `Action: restart`.
    public let restartRequired: Bool

    public init(
        source: UpdateSource, name: String, displayName: String? = nil,
        currentVersion: String?, latestVersion: String,
        needsPassword: Bool = false, notifyOnly: NotifyReason? = nil, restartRequired: Bool = false
    ) {
        self.source = source
        self.name = name
        self.displayName = displayName ?? name
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.needsPassword = needsPassword
        self.notifyOnly = notifyOnly
        self.restartRequired = restartRequired
    }
}

/// A problem with one entry (bad name, one broken cask) that does not invalidate the rest.
public struct CheckIssue: Codable, Hashable, Sendable {
    public let subject: String
    public let message: String
    public init(subject: String, message: String) {
        self.subject = subject
        self.message = message
    }
}

public enum SourceStatus: Codable, Hashable, Sendable {
    case ok
    /// The tool is not installed: the source is hidden (App Store shows "Install mas").
    case toolMissing
    case failed(String)
}

/// Result for one tool. One failing source never hides the others.
public struct SourceResult: Codable, Hashable, Sendable {
    public let target: CheckTarget
    public let status: SourceStatus
    public let items: [UpdateItem]
    public let issues: [CheckIssue]

    public init(target: CheckTarget, status: SourceStatus = .ok, items: [UpdateItem] = [], issues: [CheckIssue] = []) {
        self.target = target
        self.status = status
        self.items = items
        self.issues = issues
    }

    public static func failed(_ target: CheckTarget, _ message: String) -> SourceResult {
        SourceResult(target: target, status: .failed(message))
    }
}
