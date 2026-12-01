import Foundation

/// Last check results on disk, so the menu shows them right after launch.
public struct StoredResults: Codable, Equatable, Sendable {
    public var checkedAt: Date?
    public var results: [SourceResult]
    public init(checkedAt: Date?, results: [SourceResult]) { self.checkedAt = checkedAt; self.results = results }
}

public struct ResultsStore: Sendable {
    public let fileURL: URL

    public init(directory: URL = RunStateStore.defaultDirectory) {
        fileURL = directory.appendingPathComponent("last-results.json")
    }

    public func save(_ stored: StoredResults) {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(stored) { try? data.write(to: fileURL, options: .atomic) }
    }

    public func load() -> StoredResults? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(StoredResults.self, from: data)
    }
}

/// Which items of a fresh check were not in the previous result (drives the "N new updates" notification).
public enum NewItems {
    /// Items of successfully checked sources whose id is not in `previous`. A failed or missing source
    /// contributes nothing. `previous == nil` (no earlier result at all) counts everything as new.
    public static func diff(previous: [SourceResult]?, current: [SourceResult]) -> [UpdateItem] {
        let known = Set((previous ?? []).flatMap { $0.items.map(\.id) })
        return current.filter { $0.status == .ok }.flatMap(\.items).filter { !known.contains($0.id) }
    }

    /// Title and body of the notification, nil when there is nothing new.
    public static func message(for items: [UpdateItem], sampleNames: Int = 3) -> (title: String, body: String)? {
        guard !items.isEmpty else { return nil }
        let title = items.count == 1 ? "1 new update" : "\(items.count) new updates"
        let names = items.prefix(sampleNames).map(\.displayName).joined(separator: ", ")
        let more = items.count - sampleNames
        return (title, more > 0 ? "\(names) and \(more) more" : names)
    }
}

/// Ids of advisories (macOS: labels of security-only releases) that a notification already announced, kept next to
/// `last-results.json` so a relaunch does not announce them again.
public struct NotifiedAdvisoryStore: Sendable {
    public let fileURL: URL

    public init(directory: URL = RunStateStore.defaultDirectory) {
        fileURL = directory.appendingPathComponent("notified-advisories.json")
    }

    public func load() -> Set<String> {
        guard let data = try? Data(contentsOf: fileURL), let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(list)
    }

    public func save(_ ids: Set<String>) {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(ids.sorted()) { try? data.write(to: fileURL, options: .atomic) }
    }
}

/// What one check announces when advisories are involved.
public struct SecurityNotification: Equatable, Sendable {
    public let title: String
    public let body: String
    /// Ids to add to the notified set once this notification is posted.
    public let notifiedKeys: Set<String>
}

public extension NewItems {
    /// The notification keys of an item, one group per advisory (all its aliases) or one for a security-only macOS
    /// release (its label). Keys are per item (`source:name|id`): the same advisory on npm `next` and pnpm `next` are
    /// two installs and each gets its own notice.
    static func securityKeys(of item: UpdateItem) -> [[String]] {
        var groups = item.advisories.filter { $0.severity.earnsBadge }.map { $0.ids.map { "\(item.id)|\($0)" } }
        if item.securityOnlyRelease { groups.append(["\(item.id)|\(item.name)"]) }
        return groups
    }

    /// Items of `current` (successfully checked sources) with an advisory that was never notified, each with the keys
    /// of those advisories.
    static func newSecurityItems(current: [SourceResult], notified: Set<String>) -> [(item: UpdateItem, keys: Set<String>)] {
        current.filter { $0.status == .ok }.flatMap(\.items).compactMap { item in
            let fresh = securityKeys(of: item).filter { Set($0).isDisjoint(with: notified) }
            return fresh.isEmpty ? nil : (item, Set(fresh.flatMap { $0 }))
        }
    }

    /// Notification for a check that found advisories never announced before; nil when it found none (the caller then
    /// uses `message(for:)`). Title "N security fixes" (all new ones macOS: "Security-only macOS release"); body
    /// "next, serve · 9 other updates" (names by severity then name; more than 2: "next, pm2 and 4 more").
    /// `newItems` are the items new in this check (`diff`); "other updates" counts those that are not security items.
    static func securityMessage(newItems: [UpdateItem], current: [SourceResult], notified: Set<String>) -> SecurityNotification? {
        let secured = newSecurityItems(current: current, notified: notified)
        guard !secured.isEmpty else { return nil }
        let items = secured.map(\.item)
        let allMac = items.allSatisfy { $0.securityOnlyRelease && $0.advisories.isEmpty }
        let title = allMac ? "Security-only macOS release" : items.count == 1 ? "1 security fix" : "\(items.count) security fixes"
        func rank(_ i: UpdateItem) -> Int { i.highestSeverity.flatMap { AdvisorySeverity.allCases.firstIndex(of: $0) } ?? -1 }
        let ordered = items.sorted {
            rank($0) != rank($1) ? rank($0) > rank($1) : $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
        // The count above is per item; the body lists each name once (npm and pnpm `next` read as "next").
        var seenNames = Set<String>()
        let names = ordered.map(\.displayName).filter { seenNames.insert($0).inserted }
        var body = names.count > 2 ? "\(names[0]), \(names[1]) and \(names.count - 2) more" : names.joined(separator: ", ")
        let securityIDs = Set(items.map(\.id))
        let others = newItems.filter { !securityIDs.contains($0.id) }.count
        if others > 0 { body += " · \(others) other update\(others == 1 ? "" : "s")" }
        return SecurityNotification(title: title, body: body, notifiedKeys: Set(secured.flatMap(\.keys)))
    }
}
