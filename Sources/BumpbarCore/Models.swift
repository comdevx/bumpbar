import Foundation

public let version = "0.4.0"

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
    /// macOS only: a security-only release (Background Security Improvement, Rapid Security Response, `26.6.1 (a)`).
    /// Details are a link to Apple's security releases page (`SecurityAdvisory.appleSecurityReleasesURL`).
    public let securityOnlyRelease: Bool
    /// npm/pnpm/uv: the HIGH/CRITICAL advisories that the offered version fixes (empty when none or unknown).
    /// Decoding a file written before D-014 yields an empty list.
    public let advisories: [SecurityAdvisory]

    public init(
        source: UpdateSource, name: String, displayName: String? = nil,
        currentVersion: String?, latestVersion: String,
        needsPassword: Bool = false, notifyOnly: NotifyReason? = nil, restartRequired: Bool = false,
        securityOnlyRelease: Bool = false, advisories: [SecurityAdvisory] = []
    ) {
        self.source = source
        self.name = name
        self.displayName = displayName ?? name
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.needsPassword = needsPassword
        self.notifyOnly = notifyOnly
        self.restartRequired = restartRequired
        self.securityOnlyRelease = securityOnlyRelease
        self.advisories = advisories
    }

    private enum CodingKeys: String, CodingKey {
        case source, name, displayName, currentVersion, latestVersion, needsPassword, notifyOnly, restartRequired
        case securityOnlyRelease, advisories
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(UpdateSource.self, forKey: .source)
        name = try c.decode(String.self, forKey: .name)
        displayName = try c.decode(String.self, forKey: .displayName)
        currentVersion = try c.decodeIfPresent(String.self, forKey: .currentVersion)
        latestVersion = try c.decode(String.self, forKey: .latestVersion)
        needsPassword = try c.decode(Bool.self, forKey: .needsPassword)
        notifyOnly = try c.decodeIfPresent(NotifyReason.self, forKey: .notifyOnly)
        restartRequired = try c.decode(Bool.self, forKey: .restartRequired)
        securityOnlyRelease = try c.decodeIfPresent(Bool.self, forKey: .securityOnlyRelease) ?? false
        advisories = (try c.decodeIfPresent([LossyAdvisory].self, forKey: .advisories) ?? []).compactMap(\.value)
    }

    /// A copy with the given advisories (everything else unchanged).
    public func withAdvisories(_ advisories: [SecurityAdvisory]) -> UpdateItem {
        UpdateItem(source: source, name: name, displayName: displayName, currentVersion: currentVersion,
                   latestVersion: latestVersion, needsPassword: needsPassword, notifyOnly: notifyOnly,
                   restartRequired: restartRequired, securityOnlyRelease: securityOnlyRelease, advisories: advisories)
    }

    /// Highest severity among the advisories that earn the badge; nil when there is none.
    public var highestSeverity: AdvisorySeverity? {
        advisories.map(\.severity).filter(\.earnsBadge).max()
    }

    /// The update closes a HIGH/CRITICAL advisory (npm, pnpm, uv) or is a security-only macOS release.
    public var isSecurityFix: Bool { highestSeverity != nil || securityOnlyRelease }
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
