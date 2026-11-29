import Foundation

public struct CommandResult: Sendable, Equatable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool
    /// The executable could not be found or launched (tool not installed).
    public var notFound: Bool
    /// The timeout fired and the command (or one of its pipes) was still alive when the runner gave
    /// up waiting: something may still be running (a root child under sudo that could not be signalled).
    public var stillRunning: Bool

    public init(exitCode: Int32, stdout: String = "", stderr: String = "", timedOut: Bool = false, notFound: Bool = false, stillRunning: Bool = false) {
        self.stillRunning = stillRunning
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.notFound = notFound
    }
}

/// Hooks for runs that need more than "start, wait, kill the group".
public struct RunOptions: Sendable {
    /// Called with the child's pid (= its process group id) right after it was spawned and before
    /// it executes a single instruction (it starts suspended when this is set).
    public var onSpawn: (@Sendable (pid_t) -> Void)?
    /// Called on timeout instead of the group kill. Returns true when it took over termination
    /// (it signalled processes the runner cannot, e.g. sudo for a root child); the runner then only
    /// sends SIGTERM to the group, never SIGKILL, and waits up to `timeoutEscalationWait` for the
    /// pipes to close before reporting `stillRunning`.
    public var onTimeout: (@Sendable () -> Bool)?
    public var timeoutEscalationWait: TimeInterval
    /// Called with the output captured so far (stdout, stderr) while the command runs, at most once per
    /// `outputInterval` and only when something new arrived. Never called after the run returned. Runs on a
    /// background queue; the callback must be thread-safe and quick.
    public var onOutput: (@Sendable (_ stdout: String, _ stderr: String) -> Void)?
    public var outputInterval: TimeInterval

    public init(onSpawn: (@Sendable (pid_t) -> Void)? = nil, onTimeout: (@Sendable () -> Bool)? = nil, timeoutEscalationWait: TimeInterval = 60,
                onOutput: (@Sendable (_ stdout: String, _ stderr: String) -> Void)? = nil, outputInterval: TimeInterval = 1) {
        self.onSpawn = onSpawn
        self.onTimeout = onTimeout
        self.timeoutEscalationWait = timeoutEscalationWait
        self.onOutput = onOutput
        self.outputInterval = outputInterval
    }
}

public protocol CommandRunner: Sendable {
    /// `executable` is an absolute path or a bare name looked up in `environment["PATH"]`.
    /// Arguments are an argv array; nothing is ever interpreted by a shell.
    func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval) async -> CommandResult
    func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval, options: RunOptions) async -> CommandResult
}

public extension CommandRunner {
    /// Runners that do not support the hooks ignore them.
    func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval, options: RunOptions) async -> CommandResult {
        await run(executable: executable, arguments: arguments, environment: environment, timeout: timeout)
    }
}

public enum BumpbarEnvironment {
    /// Fixed PATH of the plan (a GUI app starts with launchd's minimal PATH).
    public static func path(home: String = NSHomeDirectory()) -> String {
        [
            "/opt/homebrew/bin", "/opt/homebrew/sbin", "\(home)/.cargo/bin", "\(home)/.local/bin",
            "\(home)/Library/pnpm", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
        ].joined(separator: ":")
    }

    /// The child environment: fixed PATH and HOMEBREW_NO_AUTO_UPDATE=1, plus HOME/USER/LOGNAME/TMPDIR
    /// (copied, tools break without them). Nothing else is inherited.
    public static func standard(home: String = NSHomeDirectory(), inherited: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env: [String: String] = [
            "PATH": path(home: home),
            "HOMEBREW_NO_AUTO_UPDATE": "1",
            "HOME": home,
        ]
        for key in ["USER", "LOGNAME", "TMPDIR"] {
            if let v = inherited[key] { env[key] = v }
        }
        return env
    }
}

/// Thread-safe holders for the runner's helper threads. Flags and each output buffer have their own
/// lock, so the timer never waits behind a reader that is busy appending.
private final class RunnerState: @unchecked Sendable {
    /// Captured output is capped per stream; the rest is read and dropped so the child never blocks.
    static let captureLimit = 32 * 1024 * 1024
    private let flagLock = NSLock()
    private var timedOutFlag = false
    private var readersDoneFlag = false
    private var leaderCode: Int32?
    private var gaveUpFlag = false
    private let outLock = NSLock()
    private var out = Data()
    private let errLock = NSLock()
    private var err = Data()

    func append(_ d: Data, toErr: Bool) {
        let l = toErr ? errLock : outLock
        l.withLock {
            let room = Self.captureLimit - (toErr ? err.count : out.count)
            guard room > 0 else { return }
            let piece = d.count > room ? d.prefix(room) : d
            if toErr { err.append(piece) } else { out.append(piece) }
        }
    }
    func markTimedOut() { flagLock.withLock { timedOutFlag = true } }
    func markReadersDone() { flagLock.withLock { readersDoneFlag = true } }
    func setLeaderCode(_ c: Int32) { flagLock.withLock { leaderCode = c } }
    func markGaveUp() { flagLock.withLock { gaveUpFlag = true } }
    var gaveUp: Bool { flagLock.withLock { gaveUpFlag } }
    var readersDone: Bool { flagLock.withLock { readersDoneFlag } }
    var timedOut: Bool { flagLock.withLock { timedOutFlag } }
    var exitCode: Int32? { flagLock.withLock { leaderCode } }
    var stdout: Data { outLock.withLock { out } }
    var stderr: Data { errLock.withLock { err } }
}

/// Signals to the child's process group. The leader is reaped only after `close()`, so the pgid
/// cannot be reused while signals may still be sent; after `close()` nothing is ever signalled.
private final class GroupGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var closed = false
    private let pgid: pid_t
    init(_ pgid: pid_t) { self.pgid = pgid }
    func signal(_ sig: Int32) { lock.withLock { if !closed { killpg(pgid, sig) } } }
    func close() { lock.withLock { closed = true } }
}

/// Reads a pipe to EOF on a blocking thread, handing each chunk over as it arrives.
private func drain(_ fd: Int32, _ sink: (Data) -> Void) {
    var buf = [UInt8](repeating: 0, count: 16 * 1024)
    while true {
        let n = buf.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        if n > 0 { sink(Data(buf[0..<n])) }
        else if n < 0 && errno == EINTR { continue }
        else { break }
    }
}

/// Real runner. argv only, never a shell. The child runs in its own process group
/// (`POSIX_SPAWN_SETPGROUP`); a timeout sends SIGTERM, then SIGKILL, to the whole group, so
/// grandchildren that keep the output pipes open cannot hang the run. After the child exits,
/// pipes still held open by leftovers are given `drainGrace` seconds, then the group is killed.
public struct ProcessRunner: CommandRunner {
    /// Grace period between SIGTERM and SIGKILL on timeout.
    public var killGrace: TimeInterval
    /// How long leftovers may hold the pipes open after the child itself has exited.
    public var drainGrace: TimeInterval

    public init(killGrace: TimeInterval = 2, drainGrace: TimeInterval = 5) {
        self.killGrace = killGrace
        self.drainGrace = drainGrace
    }

    static func resolve(_ executable: String, path: String?) -> String? {
        let fm = FileManager.default
        if executable.contains("/") {
            return fm.isExecutableFile(atPath: executable) ? executable : nil
        }
        for dir in (path ?? "").split(separator: ":") {
            let candidate = "\(dir)/\(executable)"
            if fm.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    public func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval) async -> CommandResult {
        await run(executable: executable, arguments: arguments, environment: environment, timeout: timeout, options: RunOptions())
    }

    public func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval, options: RunOptions) async -> CommandResult {
        guard let path = Self.resolve(executable, path: environment["PATH"]) else {
            return CommandResult(exitCode: 127, stderr: "\(executable): command not found", notFound: true)
        }
        var outFds: [Int32] = [0, 0]
        var errFds: [Int32] = [0, 0]
        guard pipe(&outFds) == 0 else { return CommandResult(exitCode: 127, stderr: "pipe failed", notFound: true) }
        guard pipe(&errFds) == 0 else {
            close(outFds[0]); close(outFds[1])
            return CommandResult(exitCode: 127, stderr: "pipe failed", notFound: true)
        }
        for fd in [outFds[0], errFds[0]] { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, outFds[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errFds[1], 2)
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        // Own process group; every fd not explicitly passed above is closed in the child.
        // With `onSpawn` the child starts suspended so the hook runs before it can do anything.
        var spawnFlags = Int32(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)
        if options.onSpawn != nil { spawnFlags |= Int32(POSIX_SPAWN_START_SUSPENDED) }
        posix_spawnattr_setflags(&attr, Int16(spawnFlags))
        posix_spawnattr_setpgroup(&attr, 0)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attr)
        }

        let argv: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for p in argv { free(p) }; for p in envp { free(p) } }

        var pid: pid_t = 0
        let rc = posix_spawn(&pid, path, &actions, &attr, argv, envp)
        close(outFds[1]); close(errFds[1])
        guard rc == 0 else {
            close(outFds[0]); close(errFds[0])
            return CommandResult(exitCode: 127, stderr: "\(executable): \(String(cString: strerror(rc)))", notFound: true)
        }

        if let onSpawn = options.onSpawn {
            onSpawn(pid)
            kill(pid, SIGCONT)
        }

        let state = RunnerState()
        let group = GroupGuard(pid)
        let leaderExited = DispatchSemaphore(value: 0)
        let mayReap = DispatchSemaphore(value: 0)
        let readers = DispatchGroup()
        let grace = killGrace
        let drainLimit = drainGrace
        let escalationWait = options.timeoutEscalationWait
        let onTimeout = options.onTimeout
        let handledByHook = HandledFlag()

        // Waits for the leader to exit WITHOUT reaping it: a zombie leader keeps the pgid reserved, so
        // no signal can ever reach a recycled group. Reaped once the run is over (`mayReap`).
        DispatchQueue.global().async {
            var info = siginfo_t()
            while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) < 0 && errno == EINTR {}
            let code: Int32 = info.si_code == CLD_EXITED ? info.si_status : 128 + info.si_status
            state.setLeaderCode(code)
            leaderExited.signal()
            mayReap.wait()
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        }
        readers.enter()
        DispatchQueue.global().async { drain(outFds[0]) { state.append($0, toErr: false) }; close(outFds[0]); readers.leave() }
        readers.enter()
        DispatchQueue.global().async { drain(errFds[0]) { state.append($0, toErr: true) }; close(errFds[0]); readers.leave() }

        let escalationDeadline = Mutable<DispatchTime?>(nil)

        // Streaming: snapshots of the captured output while the command runs (only when something changed).
        var streamTimer: DispatchSourceTimer?
        if let onOutput = options.onOutput {
            let interval = max(0.01, options.outputInterval)
            let seen = Mutable<Int>(0)
            let source = DispatchSource.makeTimerSource(queue: DispatchQueue.global())
            source.schedule(deadline: .now() + interval, repeating: interval)
            source.setEventHandler {
                guard !state.readersDone else { return }
                let out = state.stdout, err = state.stderr
                let size = out.count + err.count
                guard size != seen.get() else { return }
                seen.set(size)
                onOutput(String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
            }
            source.resume()
            streamTimer = source
        }
        let streamTimerBox = Mutable<DispatchSourceTimer?>(streamTimer)

        // Timeout: signal the whole group even if the leader is already gone (leftovers hold the pipes).
        let timer = DispatchWorkItem {
            guard !state.readersDone else { return }
            state.markTimedOut()
            if let onTimeout, onTimeout() {
                // A hook took over (sudo was signalled). The group only gets SIGTERM: SIGKILL on sudo
                // would orphan its root child. Give up waiting after `escalationWait`.
                handledByHook.set()
                group.signal(SIGTERM)
                DispatchQueue.global().asyncAfter(deadline: .now() + escalationWait) { state.markGaveUp() }
            } else {
                group.signal(SIGTERM)
                let deadline = DispatchTime.now() + grace
                escalationDeadline.set(deadline)
                DispatchQueue.global().asyncAfter(deadline: deadline) { group.signal(SIGKILL) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)

        return await withCheckedContinuation { (cont: CheckedContinuation<CommandResult, Never>) in
            DispatchQueue.global().async {
                // Wait for the leader; after a hook-handled timeout only until the give-up time.
                while leaderExited.wait(timeout: .now() + 0.1) == .timedOut {
                    if state.gaveUp { break }
                }
                // Leader gone: wait for EOF on both pipes, but not forever.
                var pipesClosed = true
                if state.exitCode != nil {
                    if readers.wait(timeout: .now() + drainLimit) == .timedOut {
                        if handledByHook.isSet {
                            // Never SIGKILL a sudo family: wait for the pipes until the give-up time.
                            while readers.wait(timeout: .now() + 0.1) == .timedOut {
                                if state.gaveUp { pipesClosed = false; break }
                            }
                        } else {
                            // Leftovers keep the pipes open. Kill them, then give the readers a moment.
                            group.signal(SIGKILL)
                            _ = readers.wait(timeout: .now() + 1)
                        }
                    }
                }
                let leaderDone = state.exitCode != nil
                let stillRunning = handledByHook.isSet && (!leaderDone || !pipesClosed)
                state.markReadersDone()
                timer.cancel()
                streamTimerBox.get()?.cancel()
                // The grace period of a plain timeout kill is honoured before the group is closed.
                if state.timedOut, !handledByHook.isSet, let deadline = escalationDeadline.get() {
                    if deadline > .now() {
                        let remainingNs = deadline.uptimeNanoseconds - DispatchTime.now().uptimeNanoseconds
                        usleep(UInt32(min(remainingNs / 1000, 5_000_000)))
                    }
                    group.signal(SIGKILL)
                }
                group.close()
                mayReap.signal()
                // Pipes still open (a leftover escaped the group): return what we have; the reader
                // threads end on their own when the leftover dies.
                cont.resume(returning: CommandResult(
                    exitCode: state.exitCode ?? 1,
                    stdout: String(decoding: state.stdout, as: UTF8.self),
                    stderr: String(decoding: state.stderr, as: UTF8.self),
                    timedOut: state.timedOut,
                    stillRunning: stillRunning
                ))
            }
        }
    }
}

private final class HandledFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.withLock { flag = true } }
    var isSet: Bool { lock.withLock { flag } }
}

private final class Mutable<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ v: T) { value = v }
    func set(_ v: T) { lock.withLock { value = v } }
    func get() -> T { lock.withLock { value } }
}
