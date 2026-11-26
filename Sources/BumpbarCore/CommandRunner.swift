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

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var timedOut = false
    func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
    func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    func markTimedOut() { lock.lock(); timedOut = true; lock.unlock() }
    func wasTimedOut() -> Bool { lock.lock(); defer { lock.unlock() }; return timedOut }
}

/// Real `Process`-based runner. argv only, never a shell; the timeout terminates the process.
public struct ProcessRunner: CommandRunner {
    /// Grace period between SIGTERM and SIGKILL on timeout.
    public var killGrace: TimeInterval

    public init(killGrace: TimeInterval = 2) { self.killGrace = killGrace }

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
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        let group = DispatchGroup()
        let outBox = DataBox()
        let errBox = DataBox()
        let flags = DataBox()
        let grace = killGrace

        group.enter() // termination
        process.terminationHandler = { _ in group.leave() }
        do {
            try process.run()
        } catch {
            return CommandResult(exitCode: 127, stderr: "\(executable): \(error.localizedDescription)", notFound: true)
        }
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()

        group.enter()
        DispatchQueue.global().async {
            outBox.set((try? outPipe.fileHandleForReading.readToEnd()) ?? Data())
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            errBox.set((try? errPipe.fileHandleForReading.readToEnd()) ?? Data())
            group.leave()
        }

        let pid = process.processIdentifier
        let timer = DispatchWorkItem {
            guard process.isRunning else { return }
            flags.markTimedOut()
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + grace) {
                if process.isRunning { kill(pid, SIGKILL) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)

        return await withCheckedContinuation { (cont: CheckedContinuation<CommandResult, Never>) in
            group.notify(queue: .global()) {
                timer.cancel()
                let code: Int32 = process.terminationReason == .uncaughtSignal
                    ? 128 + process.terminationStatus : process.terminationStatus
                cont.resume(returning: CommandResult(
                    exitCode: code,
                    stdout: String(decoding: outBox.get(), as: UTF8.self),
                    stderr: String(decoding: errBox.get(), as: UTF8.self),
                    timedOut: flags.wasTimedOut()
                ))
            }
        }
    }
}
