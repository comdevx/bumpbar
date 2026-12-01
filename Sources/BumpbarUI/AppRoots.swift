import SwiftUI
import AppKit
import BumpbarCore

/// Popover content of the `MenuBarExtra`: reads the model, forwards actions, opens the other windows.
public struct PopoverRoot: View {
    let model: AppModel
    /// The status item window the popover stays anchored under (tests pass a fake one).
    let statusItemWindow: @MainActor () -> NSWindow?
    @Environment(\.openWindow) private var openWindow

    public init(model: AppModel) { self.init(model: model, statusItemWindow: { StatusItemPopover.statusItemWindow() }) }
    init(model: AppModel, statusItemWindow: @escaping @MainActor () -> NSWindow?) {
        self.model = model; self.statusItemWindow = statusItemWindow
    }

    public var body: some View {
        PopoverView(
            state: model.popoverState,
            actions: model.actions(
                openSettings: { [openWindow] in NSApp.activate(ignoringOtherApps: true); openWindow(id: WindowID.settings) },
                openLog: { [openWindow] in NSApp.activate(ignoringOtherApps: true); openWindow(id: WindowID.log) }),
            maxListHeight: max(240, (NSScreen.main?.visibleFrame.height ?? 900) * 0.75 - 195))
        .background(WindowFitter(onShow: { [model] in model.popoverOpened() }, statusItemWindow: statusItemWindow,
                                 onHide: { [model] in model.popoverClosed() }))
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
                    onReveal: { model.revealLog() }, onRetry: { Task { await model.retryViewedItem() } },
                    retry: model.logRetry, copied: model.copiedLogButton)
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
    @Environment(\.openWindow) private var openWindow
    public init(model: AppModel) { self.model = model }
    public var body: some View {
        MenuBarIconView(state: model.iconState, badge: model.iconBadge, foreground: .primary)
            // `--qa-open` launches only: the label exists right after launch and carries `openWindow`.
            .onAppear { [openWindow] in AppServices.shared.qaOpenWindows { openWindow(id: $0) } }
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
    private let qaOpen: QAOpen.Target?
    private var qaPresenter: PanelPromptPresenter?
    private var qaOpened = false

    private init() {
        let arguments = CommandLine.arguments
        qa = QAPasswordCheck.isRequested(arguments)
        qaOpen = QAOpen.parse(arguments)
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
        // QA window launches use their own defaults domain and a login item stand-in: nothing real is touched.
        let qaDefaults = qaOpen == nil ? nil : UserDefaults(suiteName: "com.local.bumpbar.qa-open")
        if let qaDefaults { qaDefaults.removePersistentDomain(forName: "com.local.bumpbar.qa-open") }
        model = Self.makeModel(arguments: arguments, environment: ProcessInfo.processInfo.environment,
                               checker: SourceChecker(runner: runner), runner: updater,
                               defaults: qaDefaults ?? .standard, notifier: notifier, resultsStore: resultsStore,
                               runStateStore: runStateStore, releaseFetcher: GitHubReleaseFetcher(),
                               advisoryFetcher: URLSessionAdvisoryFetcher(), notifiedStore: NotifiedAdvisoryStore(),
                               loginItem: qaOpen == nil ? ServiceLoginItem() : QALoginItem())
        if qaOpen == nil { model.restoreAtLaunch() }
        // QA and demo launches never start a real check by opening the popover.
        model.autoCheckOnOpen = !qa && qaOpen == nil && ProcessInfo.processInfo.environment["BUMPBAR_DEMO_ITEMS"] == nil
        model.confirmQuitDuringRun = { Self.confirmQuit() }
        model.beforeTerminate = { [broker] in broker.wipe() }
        model.terminateApp = { NSApp.terminate(nil) }
        Self.wireNotificationClick(notifier) { StatusItemPopover.open() }
    }

    /// A click on a notification opens the popover (task 15 inventory row N1).
    static func wireNotificationClick(_ notifier: UserNotifier, open: @escaping @MainActor () -> Void) {
        notifier.onClick = open
    }

    /// Builds the app model; the single place that decides whether it gets the real results store. QA and demo
    /// launches get none, so they can never write last-results.json.
    static func makeModel(arguments: [String], environment: [String: String],
                          checker: any Checking, runner: any Updating, defaults: UserDefaults,
                          notifier: (any Notifying)?, resultsStore: ResultsStore, runStateStore: RunStateStore?,
                          releaseFetcher: (any ReleaseFetching)? = nil, advisoryFetcher: (any AdvisoryFetching)? = nil,
                          notifiedStore: NotifiedAdvisoryStore? = nil, loginItem: (any LoginItemControlling)?) -> AppModel {
        let real = persistsResults(arguments: arguments, environment: environment)
        return AppModel(checker: checker, runner: runner, defaults: defaults,
                        notifier: notifier, resultsStore: real ? resultsStore : nil, runStateStore: runStateStore,
                        loginItem: loginItem, releaseFetcher: real ? releaseFetcher : nil,
                        advisoryFetcher: real ? advisoryFetcher : nil, notifiedStore: real ? notifiedStore : nil)
    }

    /// Same predicate decides the network: QA and demo launches get NO release fetcher (no request to GitHub).
    /// QA (`--qa-password-check`, `--qa-open`) and demo (`BUMPBAR_DEMO_ITEMS`) launches must never overwrite the real
    /// last-results.json (they would make the next normal launch show made-up or empty results).
    nonisolated public static func persistsResults(arguments: [String], environment: [String: String]) -> Bool {
        !QAPasswordCheck.isRequested(arguments) && !QAOpen.isRequested(arguments) && environment["BUMPBAR_DEMO_ITEMS"] == nil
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
        if let qaOpen { startQAOpen(qaOpen); return }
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

// MARK: - QA open (`--qa-open`)

extension AppServices {
    /// Applies the fixture state of the requested target; windows are opened by `qaOpenWindows` once SwiftUI is ready.
    fileprivate func startQAOpen(_ target: QAOpen.Target) {
        switch target {
        case .popover(let first, let then):
            model.qaApply(first)
            if let then {
                DispatchQueue.main.asyncAfter(deadline: .now() + QAOpen.popoverStepSeconds) { [model] in
                    MainActor.assumeIsolated { model.qaApply(then) }
                }
            }
        case .passwordPreview, .passwordWrong:
            let preview = QAFixtures.passwordModel()
            let presenter = PanelPromptPresenter()
            qaPresenter = presenter
            preview.onFinish = { [weak self] _ in MainActor.assumeIsolated { self?.qaPresenter?.close() } }
            presenter.present(preview)
            if target == .passwordWrong {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { preview.wrongPassword = true } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { MainActor.assumeIsolated { preview.wrongPassword = false } }
            }
        case .settings, .settingsHint, .log, .logLong, .logSwitch, .logRetry:
            break
        }
    }

    /// Opens the settings or log window of the requested target (called from the menu bar label once it appears).
    func qaOpenWindows(_ open: (String) -> Void) {
        guard let qaOpen, !qaOpened else { return }
        switch qaOpen {
        case .settings:
            qaOpened = true
            model.qaApply(.list)
            NSApp.activate(ignoringOtherApps: true); open(WindowID.settings)
        case .settingsHint:
            qaOpened = true
            model.qaApply(.list)
            NSApp.activate(ignoringOtherApps: true); open(WindowID.settings)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [model] in
                MainActor.assumeIsolated { model.setOpenAtLogin(true) }
            }
        case .log, .logLong:
            qaOpened = true
            model.qaSetViewedLog(QAFixtures.logContent(extraLines: qaOpen == .logLong ? 400 : 0))
            NSApp.activate(ignoringOtherApps: true); open(WindowID.log)
        case .logSwitch:
            qaOpened = true
            let tall = QAFixtures.logContent(command: QAFixtures.longCommand)
            var short = QAFixtures.logContent(); short.title = "playwright: update failed (short)"
            model.qaSetViewedLog(tall)
            NSApp.activate(ignoringOtherApps: true); open(WindowID.log)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [model] in MainActor.assumeIsolated { model.qaSetViewedLog(short) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [model] in MainActor.assumeIsolated { model.qaSetViewedLog(tall) } }
        case .logRetry:
            qaOpened = true
            // Frame 12 in time order: A (old attempt, Retry enabled) -> B (running) -> C (done, previous attempt) -> D (blocked).
            let logs = QAFixtures.retryLogs()
            model.qaSetViewedLog(logs.before)
            NSApp.activate(ignoringOtherApps: true); open(WindowID.log)
            DispatchQueue.main.asyncAfter(deadline: .now() + QAOpen.logStepSeconds) { [model] in MainActor.assumeIsolated { model.qaSetViewedLog(logs.running) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2 * QAOpen.logStepSeconds) { [model] in
                MainActor.assumeIsolated { model.qaSetViewedLog(logs.done, previous: logs.before.shortResult) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3 * QAOpen.logStepSeconds) { [model] in
                MainActor.assumeIsolated {
                    model.qaSetViewedLog(logs.before)
                    model.restoreRun(items: QAFixtures.runItems, running: true)   // another run is in progress
                }
            }
        default: break
        }
    }
}
