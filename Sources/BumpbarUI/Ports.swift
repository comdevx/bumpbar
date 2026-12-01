import Foundation
import AppKit
import BumpbarCore

/// What `AppModel` needs from the core. The real types conform below; tests pass stubs.
public protocol Checking: Sendable {
    /// Checks the targets one after another; `started` is awaited before each one begins.
    func checkAll(_ targets: [CheckTarget], started: @Sendable (CheckTarget) async -> Void) async -> [SourceResult]
}

public protocol Updating: Sendable {
    func beginCheck() async -> Bool
    func endCheck() async
    func events() async -> AsyncStream<RunEvent>
    func run(items: [UpdateItem]) async -> RunSummary?
    func stopAfterCurrent() async
}

extension SourceChecker: Checking {}
extension UpdateRunner: Updating {}

/// Things the UI asks the system to do (pasteboard, URLs, Finder). Stubbed in tests.
public protocol SystemActions: Sendable {
    func copyToPasteboard(_ text: String)
    func openAppStore()
    func openSoftwareUpdate()
    func revealInFinder(_ path: String)
    func openFolder(_ path: String)
    /// Opens a web page in the default browser. Only ever called with a validated Bumpbar release URL or a URL built from a
    /// validated advisory id / Apple's security releases page (never a URL taken from a payload).
    func openURL(_ url: URL)
}

/// Reads per-item log files (for the inline tail and the log window).
public protocol LogReading: Sendable {
    func read(path: String) -> String?
    func modificationDate(path: String) -> Date?
}

public struct FileLogReader: LogReading {
    public init() {}
    public func read(path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }
    public func modificationDate(path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
}

public struct WorkspaceSystemActions: SystemActions {
    public init() {}
    public func copyToPasteboard(_ text: String) {
        DispatchQueue.main.async {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }
    public func openAppStore() {
        DispatchQueue.main.async { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/App Store.app")) }
    }
    public func openSoftwareUpdate() {
        DispatchQueue.main.async {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension") { NSWorkspace.shared.open(url) }
        }
    }
    public func revealInFinder(_ path: String) {
        DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    }
    public func openFolder(_ path: String) {
        DispatchQueue.main.async { NSWorkspace.shared.open(URL(fileURLWithPath: (path as NSString).expandingTildeInPath)) }
    }
    public func openURL(_ url: URL) {
        DispatchQueue.main.async { NSWorkspace.shared.open(url) }
    }
}
