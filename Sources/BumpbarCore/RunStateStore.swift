import Foundation

/// Minimal state of the active run, so a killed app can report what was left unfinished.
public struct RunSnapshot: Codable, Equatable, Sendable {
    public var runID: String
    public var startedAt: Date
    public var items: [ItemRunState]
    public var finished: Bool

    public init(runID: String, startedAt: Date, items: [ItemRunState], finished: Bool) {
        self.runID = runID; self.startedAt = startedAt; self.items = items; self.finished = finished
    }
}

public struct RunStateStore: Sendable {
    public let fileURL: URL

    public static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Bumpbar", isDirectory: true)
    }

    public init(directory: URL = RunStateStore.defaultDirectory) {
        fileURL = directory.appendingPathComponent("run-state.json")
    }

    public func save(_ snapshot: RunSnapshot) {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(snapshot) { try? data.write(to: fileURL, options: .atomic) }
    }

    public func load() -> RunSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(RunSnapshot.self, from: data)
    }

    /// Call at launch. Items left Queued/Updating by a run that never finished become Interrupted;
    /// they are returned once and the snapshot is closed.
    public func recoverInterrupted() -> [ItemRunState] {
        guard var snap = load(), !snap.finished else { return [] }
        var interrupted: [ItemRunState] = []
        for i in snap.items.indices where !snap.items[i].status.isFinal {
            snap.items[i].status = .interrupted
            interrupted.append(snap.items[i])
        }
        snap.finished = true
        save(snap)
        return interrupted
    }
}
