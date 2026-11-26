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

/// The real objects of the running app, created once (the single-instance check runs before this is touched).
@MainActor
public final class AppServices {
    public static let shared = AppServices()

    public let model: AppModel
    public let broker: PasswordBroker
    public let notifier: UserNotifier
    private let qaPrompter: CapturingPrompter?
    private let runStateStore = RunStateStore()
    private let resultsStore = ResultsStore()
    private let runner: ProcessRunner
    private let qa: Bool

    private init() {
        let arguments = CommandLine.arguments
        qa = QAPasswordCheck.isRequested(arguments)
        runner = ProcessRunner()
        let askpass = (Bundle.main.executableURL?.deletingLastPathComponent() ?? URL(fileURLWithPath: "/"))
            .appendingPathComponent("bumpbar-askpass").path
        let controller = PasswordPromptController()
        let prompter: PasswordPrompter
        if qa { let c = CapturingPrompter(wrapping: controller); qaPrompter = c; prompter = c } else { qaPrompter = nil; prompter = controller }
        broker = PasswordBroker(prompter: prompter, askpassPath: askpass)
        let updater = qa
            ? UpdateRunner(runner: runner, broker: broker, stateStore: runStateStore, commandBuilder: QAPasswordCheck.commandBuilder)
            : UpdateRunner(runner: runner, broker: broker, stateStore: runStateStore)
        notifier = UserNotifier()
        let persist = Self.persistsResults(arguments: arguments, environment: ProcessInfo.processInfo.environment)
        model = AppModel(checker: SourceChecker(runner: runner), runner: updater,
                         notifier: notifier, resultsStore: persist ? resultsStore : nil, runStateStore: runStateStore,
                         loginItem: ServiceLoginItem())
        model.restoreAtLaunch()
        model.confirmQuitDuringRun = { Self.confirmQuit() }
        model.beforeTerminate = { [broker] in broker.wipe() }
        model.terminateApp = { NSApp.terminate(nil) }
        notifier.onClick = { StatusItemPopover.open() }
    }

    /// QA (`--qa-password-check`) and demo (`BUMPBAR_DEMO_ITEMS`) launches must never overwrite the real
    /// last-results.json (they would make the next normal launch show made-up or empty results).
    nonisolated public static func persistsResults(arguments: [String], environment: [String: String]) -> Bool {
        !QAPasswordCheck.isRequested(arguments) && environment["BUMPBAR_DEMO_ITEMS"] == nil
    }

    /// Manual QA only: BUMPBAR_DEMO_ITEMS=N shows N made-up npm items without running any check.
    private func applyDemoItems() -> Bool {
        guard let n = ProcessInfo.processInfo.environment["BUMPBAR_DEMO_ITEMS"].flatMap(Int.init), n > 0 else { return false }
        let items = (1...n).map { UpdateItem(source: .npm, name: "demo-tool-\($0)", currentVersion: "1.0.\($0)", latestVersion: "1.1.\($0)") }
        model.setResults([SourceResult(target: .npm, items: items)], checkedAt: Date())
        return true
    }

    /// Called once the app finished launching.
    public func start() {
        notifier.requestAuthorization()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [model] _ in
            Task { @MainActor in await model.handleWake() }
        }
        if qa { runQA(); return }
        let demo = applyDemoItems()
        Task { @MainActor in
            if demo { return }
            await self.model.startScheduling()
        }
    }

    private static func confirmQuit() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Updates are running"
        alert.informativeText = "Quit Bumpbar now? The update that is running may be left unfinished."
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: "Quit")
        return alert.runModal() == .alertSecondButtonReturn
    }

    // MARK: QA password check

    private func runQA() {
        model.setResults([SourceResult(target: .homebrew, items: [QAPasswordCheck.item])], checkedAt: Date())
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            await model.update(itemID: QAPasswordCheck.item.id)
            let st = model.runItems.first
            let statusText: String = switch st?.status { case .done?: "done"; case nil: "none"; case let s?: "\(s)" }
            let typed = qaPrompter?.lastTyped ?? []
            let roots = [LogStore.defaultDirectory, RunStateStore.defaultDirectory.appendingPathComponent("run-state.json"),
                         RunStateStore.defaultDirectory.appendingPathComponent("last-results.json")]
            let leaks = QAPasswordCheck.filesContaining(typed, under: roots)
            let text = QAPasswordCheck.report(status: statusText, logPath: st?.logPath, promptCount: qaPrompter?.promptCount ?? 0,
                                              typed: !typed.isEmpty, leaks: leaks, scanned: roots)
            try? FileManager.default.createDirectory(at: QAPasswordCheck.reportURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: QAPasswordCheck.reportURL, atomically: true, encoding: .utf8)
            qaPrompter?.zero()
            try? await Task.sleep(for: .seconds(3))
            model.requestQuit()
        }
    }
}
