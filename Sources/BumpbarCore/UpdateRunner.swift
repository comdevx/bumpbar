import Foundation

/// Serial update runner. One job at a time: an update run excludes checks and other runs.
public actor UpdateRunner {
    private enum Job { case idle, checking, updating }

    private let runner: CommandRunner
    private let broker: PasswordBroker?
    private let logStore: LogStore
    private let stateStore: RunStateStore?
    private let environment: [String: String]
    private let updateTimeout: TimeInterval
    private let verifyTimeout: TimeInterval
    private let passwordTimeoutWait: TimeInterval
    private let outputInterval: TimeInterval
    private let commandBuilder: @Sendable (UpdateItem) throws -> UpdateCommand

    private var job: Job = .idle
    private var stopRequested = false
    /// A password item may still be running (timeout under sudo): no further sudo is started.
    private var passwordItemsBlocked = false
    private var subscribers: [UUID: AsyncStream<RunEvent>.Continuation] = [:]
    private var current: [ItemRunState] = []

    public init(
        runner: CommandRunner,
        broker: PasswordBroker? = nil,
        logStore: LogStore = LogStore(),
        stateStore: RunStateStore? = nil,
        environment: [String: String] = BumpbarEnvironment.standard(),
        updateTimeout: TimeInterval = 30 * 60,
        verifyTimeout: TimeInterval = 60,
        passwordTimeoutWait: TimeInterval = 60,
        outputInterval: TimeInterval = 1,
        commandBuilder: @escaping @Sendable (UpdateItem) throws -> UpdateCommand = { try UpdateCommandBuilder.command(for: $0, allowMajor: true) }
    ) {
        self.runner = runner
        self.broker = broker
        self.logStore = logStore
        self.stateStore = stateStore
        self.environment = environment
        self.updateTimeout = updateTimeout
        self.verifyTimeout = verifyTimeout
        self.passwordTimeoutWait = passwordTimeoutWait
        self.outputInterval = outputInterval
        self.commandBuilder = commandBuilder
    }

    // MARK: Job gate

    public var isRunning: Bool { job == .updating }
    public var isBusy: Bool { job != .idle }
    /// Items of the active (or last) run with their current status.
    public var items: [ItemRunState] { current }

    /// A check may start only while nothing else runs. Pair with `endCheck()`.
    public func beginCheck() -> Bool {
        guard job == .idle else { return false }
        job = .checking
        return true
    }

    public func endCheck() { if job == .checking { job = .idle } }

    /// "Stop after current": the running item finishes, everything still queued becomes Skipped.
    /// The password is wiped at once (an open prompt is closed); queued password items become Skipped.
    public func stopAfterCurrent() {
        guard job == .updating else { return }
        stopRequested = true
        broker?.wipe()
    }

    /// Progress for the UI. Every call returns an independent stream.
    public func events() -> AsyncStream<RunEvent> {
        let id = UUID()
        return AsyncStream { cont in
            subscribers[id] = cont
            cont.onTermination = { [weak self] _ in Task { await self?.removeSubscriber(id) } }
        }
    }

    private func removeSubscriber(_ id: UUID) { subscribers[id] = nil }
    private func emit(_ e: RunEvent) { for c in subscribers.values { c.yield(e) } }

    // MARK: Run

    /// Runs the items (safe first, password items last). Returns nil, without doing anything, when a run
    /// or a check is already active. Duplicates are ignored; notify-only items are ignored too, except one major item requested alone (D-013).
    public func run(items requested: [UpdateItem]) async -> RunSummary? {
        guard job == .idle else { return nil }
        job = .updating
        stopRequested = false
        passwordItemsBlocked = false

        var seen = Set<String>()
        let unique = requested.filter { seen.insert($0.id).inserted }
        let ordered = RunPlanner.plan(unique)
        current = ordered.map { ItemRunState(item: $0) }
        let runStart = Date()
        let runID = UUID().uuidString
        logStore.pruneOldLogs()
        persist(runID: runID, started: runStart, finished: false)
        emit(.runStarted(current))

        var brokerError: String?
        if ordered.contains(where: \.needsPassword), let broker {
            do { try broker.start() } catch { brokerError = "Password helper unavailable" }
        }

        for index in current.indices {
            if stopRequested {
                finishItem(index, .skipped(reason: "Stopped"), runID, runStart)
                continue
            }
            await runItem(index, runID: runID, runStart: runStart, brokerError: brokerError)
        }

        broker?.wipe()
        let summary = RunSummary(items: current, stopped: stopRequested)
        persist(runID: runID, started: runStart, finished: true)
        emit(.runFinished(summary))
        stopRequested = false
        job = .idle
        return summary
    }

    private func setState(_ index: Int, _ mutate: (inout ItemRunState) -> Void, runID: String, runStart: Date) {
        mutate(&current[index])
        persist(runID: runID, started: runStart, finished: false)
        emit(.itemChanged(current[index]))
    }

    private func finishItem(_ index: Int, _ status: ItemStatus, _ runID: String, _ runStart: Date, note: String? = nil) {
        setState(index, { $0.status = status; if let note { $0.note = note } }, runID: runID, runStart: runStart)
    }

    private func persist(runID: String, started: Date, finished: Bool) {
        stateStore?.save(RunSnapshot(runID: runID, startedAt: started, items: current, finished: finished))
    }

    private func runItem(_ index: Int, runID: String, runStart: Date, brokerError: String?) async {
        let item = current[index].item
        let usesPassword = item.needsPassword

        if usesPassword {
            if brokerError != nil || broker == nil {
                return finishItem(index, .skipped(reason: brokerError ?? "Password helper unavailable"), runID, runStart)
            }
            if passwordItemsBlocked {
                return finishItem(index, .skipped(reason: "An earlier update may still be running"), runID, runStart)
            }
            // Wiped from outside (Stop, app quit) while the run goes on: nothing to ask with.
            if !broker!.isActive {
                return finishItem(index, .skipped(reason: stopRequested ? "Stopped" : "Password cleared"), runID, runStart)
            }
            switch broker!.passwordState {
            case .cancelled: return finishItem(index, .skipped(reason: "Password prompt cancelled"), runID, runStart)
            case .failed: return finishItem(index, .skipped(reason: "Wrong password 3 times"), runID, runStart)
            case .ready: break
            }
        }

        let command: UpdateCommand
        do { command = try commandBuilder(item) } catch {
            return finishItem(index, .failed(exitCode: nil, message: "Rejected: \(error)"), runID, runStart)
        }

        let log = logStore.create(item: item, commandLine: command.displayString, started: Date())
        setState(index, { $0.status = .updating; $0.logPath = log.url.path }, runID: runID, runStart: runStart)

        var env = environment
        if usesPassword, let broker {
            broker.beginItem(item.displayName)
            for (k, v) in broker.environment { env[k] = v }
        }
        // Output is streamed into the log file while the command runs (the log window follows it); the final
        // write below closes the stream first, so a late snapshot can never overwrite the final result.
        let stream = LogStream(log: log)
        var options = RunOptions()
        options.onOutput = { stdout, stderr in stream.snapshot(stdout: stdout, stderr: stderr) }
        options.outputInterval = outputInterval
        if usesPassword, let broker {
            // The broker serves only the process group of this child, and signals sudo on timeout.
            options.onSpawn = { [broker] pgid in broker.childStarted(pgid: pgid) }
            options.onTimeout = { [broker] in broker.terminateCurrentSudo() }
            options.timeoutEscalationWait = passwordTimeoutWait
        }
        let result = await runner.run(executable: command.executable, arguments: command.arguments, environment: env, timeout: updateTimeout, options: options)
        let outcome = usesPassword ? broker?.endItem(success: result.exitCode == 0 && !result.timedOut && !result.notFound, stderr: result.stderr) : nil
        if usesPassword && result.stillRunning {
            passwordItemsBlocked = true
            broker?.wipe()
        }

        let combined = result.stdout + "\n" + result.stderr
        var note = OutputAnalysis.installerNote(in: combined)
        var status: ItemStatus
        var logResult: String

        if result.notFound {
            status = .failed(exitCode: nil, message: "Tool not found: \(command.executable)")
        } else if result.stillRunning {
            status = .warning(message: "Timed out after \(Int(updateTimeout)) s; it may still be running")
        } else if result.timedOut {
            status = .failed(exitCode: nil, message: "Timed out after \(Int(updateTimeout)) s")
        } else if item.source == .appStore && OutputAnalysis.isAppStoreUnreachable(combined) {
            status = .failed(exitCode: result.exitCode == 0 ? nil : result.exitCode, message: OutputAnalysis.appStoreUnreachableMessage)
        } else if result.exitCode != 0 {
            switch outcome {
            case .cancelled: status = .skipped(reason: "Password prompt cancelled")
            case .tooManyWrong: status = .skipped(reason: "Wrong password 3 times")
            default: status = .failed(exitCode: result.exitCode, message: nil)
            }
        } else if item.source == .appStore {
            let verdict = await verifyAppStore(item)
            status = verdict.status
            if let extra = verdict.log { note = [note, extra].compactMap { $0 }.joined(separator: "\n") }
        } else {
            status = .done
        }

        switch status {
        case .done: logResult = "Done"
        case .failed(_, let m): logResult = "Failed" + (m.map { ": \($0)" } ?? "")
        case .skipped(let r): logResult = "Skipped: \(r)"
        case .warning(let m): logResult = "Warning: \(m)"
        default: logResult = "\(status)"
        }
        stream.finish(result: logResult, exitCode: result.timedOut ? nil : result.exitCode, note: note, stdout: result.stdout, stderr: result.stderr)
        setState(index, { $0.status = status; $0.note = note }, runID: runID, runStart: runStart)
    }

    // MARK: App Store post-check

    /// After `mas update`: still outdated, or more than one installed copy, is a Warning with the paths.
    func verifyAppStore(_ item: UpdateItem) async -> (status: ItemStatus, log: String?) {
        let outdated = await runner.run(executable: "mas", arguments: SourceChecker.masOutdatedArguments, environment: environment, timeout: verifyTimeout)
        let spotlight = await runner.run(executable: "/usr/bin/mdfind", arguments: ["kMDItemAppStoreAdamID == \(item.name)"], environment: environment, timeout: verifyTimeout)
        let paths = spotlight.stdout.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        let pathList = paths.joined(separator: ", ")

        guard outdated.exitCode == 0, !outdated.timedOut, !outdated.notFound else {
            return (.warning(message: "Could not verify the update (mas outdated failed)" + (paths.isEmpty ? "" : ": \(pathList)")),
                    "post-check: mas outdated failed (exit \(outdated.exitCode))")
        }
        let stillOutdated = ((try? MasParser.parse(outdated.stdout)) ?? []).contains { $0.name == item.name }
        if stillOutdated {
            return (.warning(message: "Still listed as outdated after the update" + (paths.isEmpty ? "" : ": \(pathList)")),
                    "post-check: still outdated; copies: \(pathList)")
        }
        if paths.count > 1 {
            return (.warning(message: "Multiple copies installed: \(pathList)"), "post-check: multiple copies: \(pathList)")
        }
        return (.done, nil)
    }
}

/// Serialises the streamed "running" snapshots and the final write of one item log: after `finish` no snapshot is written.
final class LogStream: @unchecked Sendable {
    private let lock = NSLock()
    private let log: ItemLog
    private var finished = false
    init(log: ItemLog) { self.log = log }

    func snapshot(stdout: String, stderr: String) {
        lock.withLock {
            guard !finished else { return }
            log.write(result: "running", exitCode: nil, note: nil, stdout: stdout, stderr: stderr)
        }
    }

    func finish(result: String, exitCode: Int32?, note: String?, stdout: String, stderr: String) {
        lock.withLock {
            finished = true
            log.write(result: result, exitCode: exitCode, note: note, stdout: stdout, stderr: stderr)
        }
    }
}
