import SwiftUI
import AppKit
import BumpbarCore

/// Popover content of the `MenuBarExtra`: reads the model, forwards actions, opens the other windows.
public struct PopoverRoot: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        PopoverView(
            state: model.popoverState,
            actions: model.actions(
                openSettings: { [openWindow] in NSApp.activate(ignoringOtherApps: true); openWindow(id: WindowID.settings) },
                openLog: { [openWindow] in NSApp.activate(ignoringOtherApps: true); openWindow(id: WindowID.log) }),
            maxListHeight: max(240, (NSScreen.main?.visibleFrame.height ?? 900) * 0.75 - 140))
    }
}

public enum WindowID {
    public static let settings = "settings"
    public static let log = "log"
}

/// Content of the log window (frame 6): the log chosen with "View log".
public struct LogWindowRoot: View {
    let model: AppModel
    public init(model: AppModel) { self.model = model }

    public var body: some View {
        if let content = model.viewedLog {
            LogView(content: content,
                    onCopyLog: { model.copyLog() }, onCopyCommand: { model.copyLogCommand() },
                    onReveal: { model.revealLog() }, onRetry: { Task { await model.retryViewedItem() } })
                .id(content.logPath ?? content.title)
                .navigationTitle(content.title)
        } else {
            Text("No log selected").font(.ui(13)).foregroundStyle(.secondary).frame(width: 640, height: 200)
        }
    }
}

/// Menu bar label of the app.
public struct MenuBarLabel: View {
    let model: AppModel
    public init(model: AppModel) { self.model = model }
    public var body: some View {
        MenuBarIconView(state: model.iconState, badge: model.iconBadge, foreground: .primary)
    }
}

/// Wires the real core objects into an `AppModel`.
@MainActor
public enum AppFactory {
    public static func makeModel() -> AppModel {
        let runner = ProcessRunner()
        let checker = SourceChecker(runner: runner)
        let askpass = (Bundle.main.executableURL?.deletingLastPathComponent() ?? URL(fileURLWithPath: "/"))
            .appendingPathComponent("bumpbar-askpass").path
        let broker = PasswordBroker(prompter: PasswordPromptController(), askpassPath: askpass)
        let updater = UpdateRunner(runner: runner, broker: broker, stateStore: RunStateStore())
        let model = AppModel(checker: checker, runner: updater)
        // Manual QA only: BUMPBAR_DEMO_ITEMS=N shows N made-up npm items without running any check.
        if let n = ProcessInfo.processInfo.environment["BUMPBAR_DEMO_ITEMS"].flatMap(Int.init), n > 0 {
            let items = (1...n).map { UpdateItem(source: .npm, name: "demo-tool-\($0)", currentVersion: "1.0.\($0)", latestVersion: "1.1.\($0)") }
            model.setResults([SourceResult(target: .npm, items: items)], checkedAt: Date())
        }
        return model
    }
}
