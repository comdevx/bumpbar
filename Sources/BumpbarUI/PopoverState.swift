import Foundation
import BumpbarCore

/// Everything the popover draws. Built by `AppModel`; tests may also construct it directly.
public struct PopoverState: Equatable, Sendable {
    public enum Mode: Equatable, Sendable { case list, empty, running }
    public var mode: Mode = .list
    public var title = ""
    public var subtitle = ""
    /// Refresh button shows a spinner and is disabled (checking or updating).
    public var isBusy = false
    public var filterPlaceholder: String?
    public var filterText = ""
    public var groups: [GroupState] = []
    public var emptySources = ""
    public var footer: FooterState?
    /// A newer Bumpbar release (banner between header and list); nil = no banner.
    public var update: UpdateBanner?
    /// Version line under the header (frame 11C); `.none` while the banner shows.
    public var versionLine: VersionLine = .none
    public init() {}
}

public enum VersionLine: Equatable, Sendable {
    case none
    /// "Bumpbar X . latest version" with a green check: a lookup succeeded and no newer release exists.
    case latest(String)
    /// "Bumpbar X": no successful lookup yet, offline, no fetcher, or the newer release was hidden.
    case plain(String)
}

public struct UpdateBanner: Equatable, Sendable {
    public var latest: String
    public var current: String
    public init(latest: String, current: String) { self.latest = latest; self.current = current }
}

public struct GroupState: Identifiable, Equatable, Sendable {
    public enum Link: Equatable, Sendable {
        case updateGroup(String)
        case openAppStore
    }
    public var id: String
    public var title: String
    public var count: Int
    /// nil: no chevron (list too short to collapse); true when collapsed.
    public var collapsed: Bool?
    public var link: Link?
    public var rows: [RowState] = []
    public var more: MoreState?
    public var major: MajorState?
    public init(id: String, title: String, count: Int, collapsed: Bool? = nil, link: Link? = nil,
                rows: [RowState] = [], more: MoreState? = nil, major: MajorState? = nil) {
        self.id = id; self.title = title; self.count = count; self.collapsed = collapsed
        self.link = link; self.rows = rows; self.more = more; self.major = major
    }
}

public struct MoreState: Equatable, Sendable {
    public var count: Int
    public var sample: String
    public init(count: Int, sample: String) { self.count = count; self.sample = sample }
}

public struct MajorState: Equatable, Sendable {
    public var count: Int
    public var expanded: Bool
    public var rows: [RowState]
    public init(count: Int, expanded: Bool, rows: [RowState]) { self.count = count; self.expanded = expanded; self.rows = rows }
}

public enum RowTag: Equatable, Sendable { case password, major, restart }

public enum RowStatus: Equatable, Sendable { case queued, updating, done, failed, skipped, warning, interrupted }

public enum RowTrailing: Equatable, Sendable {
    case update
    /// Major npm/pnpm row (D-013): copy-command icon button and an Update button that runs only this item.
    case copyAndUpdate
    case openSoftwareUpdate
    case status(RowStatus, canViewLog: Bool)
}

public struct RowState: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    /// "Homebrew" on rows of the "Needs password" group.
    public var sourcePrefix: String?
    public var from: String?
    public var to: String
    public var extra: String?
    public var tags: [RowTag]
    public var trailing: RowTrailing
    public var logTail: String?
    /// The copy-command icon shows the green "Copied" check (frame 15).
    public var copied: Bool
    public init(id: String, name: String, sourcePrefix: String? = nil, from: String?, to: String, extra: String? = nil,
                tags: [RowTag] = [], trailing: RowTrailing, logTail: String? = nil, copied: Bool = false) {
        self.copied = copied
        self.id = id; self.name = name; self.sourcePrefix = sourcePrefix; self.from = from; self.to = to
        self.extra = extra; self.tags = tags; self.trailing = trailing; self.logTail = logTail
    }
}

public enum FooterState: Equatable, Sendable {
    case updateAll(count: Int, note: String?)
    case stop(requested: Bool)
    case done
}

/// User actions from the popover. Item and group ids are `UpdateItem.id` / `GroupState.id`.
public struct PopoverActions: Sendable {
    public var checkNow: @Sendable @MainActor () -> Void = {}
    public var openSettings: @Sendable @MainActor () -> Void = {}
    public var quit: @Sendable @MainActor () -> Void = {}
    public var updateItem: @Sendable @MainActor (String) -> Void = { _ in }
    public var updateGroup: @Sendable @MainActor (String) -> Void = { _ in }
    public var updateAll: @Sendable @MainActor () -> Void = {}
    public var stop: @Sendable @MainActor () -> Void = {}
    public var viewLog: @Sendable @MainActor (String) -> Void = { _ in }
    public var copyCommand: @Sendable @MainActor (String) -> Void = { _ in }
    public var openAppStore: @Sendable @MainActor () -> Void = {}
    public var openSoftwareUpdate: @Sendable @MainActor () -> Void = {}
    public var toggleGroup: @Sendable @MainActor (String) -> Void = { _ in }
    public var showMore: @Sendable @MainActor (String) -> Void = { _ in }
    public var toggleMajor: @Sendable @MainActor (String) -> Void = { _ in }
    public var setFilter: @Sendable @MainActor (String) -> Void = { _ in }
    public var dismissRun: @Sendable @MainActor () -> Void = {}
    public var downloadUpdate: @Sendable @MainActor () -> Void = {}
    public var dismissUpdate: @Sendable @MainActor () -> Void = {}
    public init() {}
    public static let none = PopoverActions()
}

public extension UpdateGroup {
    var title: String {
        switch self {
        case .homebrew: "Homebrew"
        case .appStore: "App Store"
        case .npm: "npm global"
        case .pnpm: "pnpm global"
        case .rustUv: "Rust / uv"
        case .macOS: "macOS"
        }
    }
}

public enum MenuBarIconState: Equatable, Sendable {
    case none
    case count(Int)
    case busy

    /// Text next to the icon: nothing for 0, "99+" from 100 on.
    public static func badgeText(for count: Int) -> String? {
        if count <= 0 { return nil }
        return count > 99 ? "99+" : String(count)
    }
}
