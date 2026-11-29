import Foundation
import BumpbarCore
@testable import BumpbarUI

final class StubChecker: Checking, @unchecked Sendable {
    var results: [SourceResult]
    private(set) var requested: [[CheckTarget]] = []
    init(_ results: [SourceResult] = []) { self.results = results }
    func checkAll(_ targets: [CheckTarget], started: @Sendable (CheckTarget) async -> Void) async -> [SourceResult] {
        requested.append(targets)
        for t in targets { await started(t) }
        return results.filter { targets.contains($0.target) }
    }
}

final class StubUpdater: Updating, @unchecked Sendable {
    private let lock = NSLock()
    private var subs: [AsyncStream<RunEvent>.Continuation] = []
    var script: ((StubUpdater, [UpdateItem]) async -> RunSummary?)?
    private(set) var ranItems: [[UpdateItem]] = []
    private(set) var stopCalls = 0
    private(set) var checkBegan = 0
    var busy = false

    func beginCheck() async -> Bool { if busy { return false }; checkBegan += 1; return true }
    func endCheck() async {}
    func events() async -> AsyncStream<RunEvent> {
        AsyncStream { c in lock.withLock { subs.append(c) } }
    }
    func emit(_ e: RunEvent) { lock.withLock { subs }.forEach { $0.yield(e) } }
    func run(items: [UpdateItem]) async -> RunSummary? {
        ranItems.append(items)
        if let script { return await script(self, items) }
        let states = RunPlanner.plan(items).map { ItemRunState(item: $0, status: .done) }
        return RunSummary(items: states, stopped: false)
    }
    func stopAfterCurrent() async { stopCalls += 1 }
}

/// One-shot gate for stub scripts: `wait()` suspends until `open()` (either order). Replaces fixed sleeps that
/// assumed the test would observe a mid-run state within a time window (flaky under load).
final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let resumeNow = lock.withLock { () -> Bool in
                if opened { return true }
                waiting.append(c); return false
            }
            if resumeNow { c.resume() }
        }
    }
    func open() {
        let pending = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            opened = true; defer { waiting = [] }; return waiting
        }
        pending.forEach { $0.resume() }
    }
}

final class StubSystem: SystemActions, @unchecked Sendable {
    private(set) var copied: [String] = []
    private(set) var calls: [String] = []
    func copyToPasteboard(_ text: String) { copied.append(text) }
    func openAppStore() { calls.append("appstore") }
    func openSoftwareUpdate() { calls.append("softwareupdate") }
    func revealInFinder(_ path: String) { calls.append("reveal:\(path)") }
    func openFolder(_ path: String) { calls.append("folder:\(path)") }
    func openURL(_ url: URL) { calls.append("url:\(url.absoluteString)") }
}

final class StubLogReader: LogReading, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]
    /// Thread-safe: tests change files while the model's follow loop reads them.
    var files: [String: String] {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }
    func set(_ path: String, _ text: String) { lock.withLock { storage[path] = text } }
    func read(path: String) -> String? { lock.withLock { storage[path] } }
    func modificationDate(path: String) -> Date? { nil }
}

func isolatedDefaults() -> UserDefaults {
    let name = "bumpbar.tests.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

func item(_ source: UpdateSource, _ name: String, _ from: String?, _ to: String, display: String? = nil,
          password: Bool = false, notify: NotifyReason? = nil, restart: Bool = false) -> UpdateItem {
    UpdateItem(source: source, name: name, displayName: display, currentVersion: from, latestVersion: to,
               needsPassword: password, notifyOnly: notify, restartRequired: restart)
}

func target(_ t: CheckTarget, _ items: [UpdateItem]) -> SourceResult { SourceResult(target: t, items: items) }
