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
