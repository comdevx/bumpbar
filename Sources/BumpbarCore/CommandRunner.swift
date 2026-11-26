import Foundation

public struct CommandResult: Sendable, Equatable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool
    /// The executable could not be found or launched (tool not installed).
    public var notFound: Bool

    public init(exitCode: Int32, stdout: String = "", stderr: String = "", timedOut: Bool = false, notFound: Bool = false) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.notFound = notFound
    }
}

public protocol CommandRunner: Sendable {
    /// `executable` is an absolute path or a bare name looked up in `environment["PATH"]`.
    /// Arguments are an argv array; nothing is ever interpreted by a shell.
    func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval) async -> CommandResult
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
    var readersDone: Bool { flagLock.withLock { readersDoneFlag } }
    var timedOut: Bool { flagLock.withLock { timedOutFlag } }
    var exitCode: Int32? { flagLock.withLock { leaderCode } }
    var stdout: Data { outLock.withLock { out } }
    var stderr: Data { errLock.withLock { err } }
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
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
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

        let state = RunnerState()
        let leaderExited = DispatchSemaphore(value: 0)
        let readers = DispatchGroup()
        let grace = killGrace
        let drainLimit = drainGrace
        let pgid = pid

        DispatchQueue.global().async {
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
            let code: Int32
            if status & 0x7f == 0 { code = (status >> 8) & 0xff }          // WIFEXITED
            else { code = 128 + (status & 0x7f) }                            // signaled
            state.setLeaderCode(code)
            leaderExited.signal()
        }
        readers.enter()
        DispatchQueue.global().async { drain(outFds[0]) { state.append($0, toErr: false) }; close(outFds[0]); readers.leave() }
        readers.enter()
        DispatchQueue.global().async { drain(errFds[0]) { state.append($0, toErr: true) }; close(errFds[0]); readers.leave() }

        func killGroup() {
            killpg(pgid, SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + grace) { killpg(pgid, SIGKILL) }
        }

        // Timeout: kill the whole group even if the leader is already gone (leftovers hold the pipes).
        let timer = DispatchWorkItem {
            guard !state.readersDone else { return }
            state.markTimedOut()
            killGroup()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)

        return await withCheckedContinuation { (cont: CheckedContinuation<CommandResult, Never>) in
            DispatchQueue.global().async {
                leaderExited.wait()
                // Leader gone: wait for EOF on both pipes, but not forever.
                if readers.wait(timeout: .now() + drainLimit) == .timedOut {
                    // Leftovers keep the pipes open. Kill them, then give the readers a moment.
                    killpg(pgid, SIGKILL)
                    _ = readers.wait(timeout: .now() + 1)
                }
                state.markReadersDone()
                timer.cancel()
                // Pipes still open (a leftover escaped the group): return what we have; the reader
                // threads end on their own when the leftover dies.
                cont.resume(returning: CommandResult(
                    exitCode: state.exitCode ?? 1,
                    stdout: String(decoding: state.stdout, as: UTF8.self),
                    stderr: String(decoding: state.stderr, as: UTF8.self),
                    timedOut: state.timedOut
                ))
            }
        }
    }
}
