import Foundation
import AppKit
import ServiceManagement
import UserNotifications
import BumpbarCore

// MARK: - Login item

public enum LoginItemStatus: Equatable, Sendable {
    case enabled, notRegistered, requiresApproval, notFound
}

@MainActor
public protocol LoginItemControlling: AnyObject {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() throws
    func openLoginItemsSettings()
}

@MainActor
public final class ServiceLoginItem: LoginItemControlling {
    public init() {}
    public var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .notRegistered: .notRegistered
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .notFound
        }
    }
    public func register() throws { try SMAppService.mainApp.register() }
    public func unregister() throws { try SMAppService.mainApp.unregister() }
    public func openLoginItemsSettings() { SMAppService.openSystemSettingsLoginItems() }
}

// MARK: - Notifications

@MainActor
public protocol Notifying: AnyObject {
    func requestAuthorization()
    func post(title: String, body: String)
}

/// Real notifications. Only constructed inside the app bundle (UNUserNotificationCenter needs a bundle).
@MainActor
public final class UserNotifier: NSObject, Notifying, UNUserNotificationCenterDelegate {
    private lazy var center = UNUserNotificationCenter.current()
    /// Called when the user clicks a notification.
    public var onClick: @MainActor () -> Void = {}

    public override convenience init() { self.init(registerDelegate: true) }

    /// Tests pass false: `UNUserNotificationCenter.current()` needs an app bundle and is never touched then.
    init(registerDelegate: Bool) {
        super.init()
        if registerDelegate { center.delegate = self }
    }

    /// What the delegate does with a click on a notification: the popover opens.
    @MainActor func handleClick() { onClick() }

    /// The system shows its permission prompt once. `authorizationStatus` can read "denied" while that prompt is
    /// still unanswered, so the status is never used to decide anything: posting is always attempted.
    public func requestAuthorization() {
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    public func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { handleClick() }
    }
}

// MARK: - Popover opening

public enum StatusItemPopover {
    /// Best effort: clicks the menu bar button of this app so the popover opens. Returns false when not found.
    @MainActor @discardableResult
    public static func open() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where String(describing: type(of: window)).contains("StatusBarWindow") {
            if let button = findButton(in: window.contentView) { button.performClick(nil); return true }
        }
        return false
    }

    /// The window that hosts this app's status item button (an `NSStatusBarWindow` at runtime), or nil.
    @MainActor
    public static func statusItemWindow() -> NSWindow? {
        NSApp.windows.first { findButton(in: $0.contentView) != nil }
    }

    @MainActor private static func findButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let b = view as? NSStatusBarButton { return b }
        for sub in view.subviews { if let b = findButton(in: sub) { return b } }
        return nil
    }
}

// MARK: - Single instance and quit decisions

public struct RunningApp: Equatable, Sendable {
    public let pid: Int32
    public let bundleID: String?
    public init(pid: Int32, bundleID: String?) { self.pid = pid; self.bundleID = bundleID }
}

public enum SingleInstance {
    public static let bundleID = "com.local.bumpbar"

    public enum Decision: Equatable, Sendable {
        case proceed
        case activateOtherAndExit(pid: Int32)
    }

    /// Another running process with our bundle id wins; the newer launch exits.
    public static func decide(running: [RunningApp], ownPID: Int32, bundleID: String = SingleInstance.bundleID) -> Decision {
        if let other = running.first(where: { $0.bundleID == bundleID && $0.pid != ownPID }) {
            return .activateOtherAndExit(pid: other.pid)
        }
        return .proceed
    }

    @MainActor
    public static func runningApps() -> [RunningApp] {
        NSWorkspace.shared.runningApplications.map { RunningApp(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier) }
    }
}

public enum QuitPolicy {
    public enum Decision: Equatable, Sendable { case quitNow, confirm }
    /// Quitting while an update run is active needs confirmation.
    public static func decide(isRunning: Bool) -> Decision { isRunning ? .confirm : .quitNow }
}
