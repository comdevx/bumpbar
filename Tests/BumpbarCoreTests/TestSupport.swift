import Foundation
@testable import BumpbarCore

enum Fixture {
    static func text(_ name: String) throws -> String {
        guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures") else {
            throw FixtureError.missing(name)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }
    enum FixtureError: Error { case missing(String) }
}

struct Call: Equatable, Sendable {
    let executable: String
    let arguments: [String]
    var line: String { ([executable] + arguments).joined(separator: " ") }
}

/// Stub runner: answers by a closure and records every call.
final class StubRunner: CommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [Call] = []
    private let handler: @Sendable (Call) -> CommandResult

    init(_ handler: @escaping @Sendable (Call) -> CommandResult) { self.handler = handler }

    var calls: [Call] { lock.withLock { _calls } }

    func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval) async -> CommandResult {
        let call = Call(executable: executable, arguments: arguments)
        lock.withLock { _calls.append(call) }
        return handler(call)
    }
}

func ok(_ stdout: String, stderr: String = "") -> CommandResult { CommandResult(exitCode: 0, stdout: stdout, stderr: stderr) }

func makeItem(_ source: UpdateSource, _ name: String, password: Bool = false, notify: NotifyReason? = nil, current: String = "1.0.0", latest: String = "1.1.0") -> UpdateItem {
    UpdateItem(source: source, name: name, currentVersion: current, latestVersion: latest, needsPassword: password, notifyOnly: notify)
}

// MARK: Task 3 helpers

enum TestPaths {
    private final class Token {}
    /// The helper is built next to the test bundles by `swift build` / `swift test`.
    static var askpass: String {
        let dirs = [Bundle.module.bundleURL, Bundle(for: Token.self).bundleURL, Bundle.main.bundleURL]
            .map { $0.deletingLastPathComponent() }
        let candidates = dirs.map { $0.appendingPathComponent("bumpbar-askpass").path }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? candidates[0]
    }
    static func tempDir(_ name: String = "t") -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bumpbar-test-\(name)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Prompter that answers from a script and records what it was asked. Never logs answers.
final class ScriptedPrompter: PasswordPrompter, @unchecked Sendable {
    struct Ask: Equatable { let item: String; let wrong: Bool; let attempt: Int }
    private let lock = NSLock()
    private var answers: [String?]
    private let repeatLast: Bool
    private var _asks: [Ask] = []

    init(_ answers: [String?], repeatLast: Bool = false) { self.answers = answers; self.repeatLast = repeatLast }

    var asks: [Ask] { lock.withLock { _asks } }

    func promptForPassword(item: String, wrongPassword: Bool, attempt: Int) async -> [UInt8]? {
        let answer: String? = lock.withLock {
            _asks.append(Ask(item: item, wrong: wrongPassword, attempt: attempt))
            if answers.count > 1 || (answers.count == 1 && !repeatLast) { return answers.removeFirst() }
            return answers.first ?? nil
        }
        return answer.map { Array($0.utf8) }
    }

    private var _dismissed = 0
    var dismissCount: Int { lock.withLock { _dismissed } }
    func dismissPrompt() { lock.withLock { _dismissed += 1 } }
}

/// Runner stub whose first call blocks until `release()`; later calls answer immediately.
final class BlockingRunner: CommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var waiter: CheckedContinuation<Void, Never>?
    private var released = false
    private var _calls: [Call] = []
    private let handler: @Sendable (Call) -> CommandResult

    init(_ handler: @escaping @Sendable (Call) -> CommandResult = { _ in ok("") }) { self.handler = handler }

    var calls: [Call] { lock.withLock { _calls } }

    func release() {
        let w: CheckedContinuation<Void, Never>? = lock.withLock { released = true; defer { waiter = nil }; return waiter }
        w?.resume()
    }

    func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval) async -> CommandResult {
        let call = Call(executable: executable, arguments: arguments)
        let first = lock.withLock { _calls.append(call); return _calls.count == 1 }
        if first {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                let resumeNow = lock.withLock { () -> Bool in
                    if released { return true }
                    waiter = c
                    return false
                }
                if resumeNow { c.resume() }
            }
        }
        return handler(call)
    }
}

func waitUntil(timeout: TimeInterval = 5, _ condition: @Sendable () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return condition()
}

/// Minimal wire client for the broker socket (what the helper does), for protocol-level tests.
func brokerRaw(socketPath: String, send text: String) -> String? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(socketPath.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
        for (i, b) in bytes.enumerated() { buf[i] = b }
        buf[bytes.count] = 0
    }
    let rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard rc == 0 else { return nil }
    var tv = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    PasswordBroker.writeAll(fd, Array(text.utf8))
    var out = [UInt8]()
    var buf = [UInt8](repeating: 0, count: 512)
    while true {
        let n = read(fd, &buf, buf.count)
        if n <= 0 { break }
        out.append(contentsOf: buf[0..<n])
    }
    return String(decoding: out, as: UTF8.self)
}

/// Token of the active run, read from the SUDO_ASKPASS link name.
func activeToken(_ broker: PasswordBroker) -> String {
    let link = broker.environment["SUDO_ASKPASS"] ?? ""
    return String((link as NSString).lastPathComponent.dropFirst(PasswordBroker.linkPrefix.count))
}


// MARK: Review-fix helpers

extension PasswordBroker {
    /// Rule-level request (bypasses the socket and the peer verification): the password as a copy.
    func handleRequest(pid: Int32, startSec: Int64 = 0, prompt: String) async -> [UInt8]? {
        let granted = await handleRequestCore(sudo: SudoIdentity(pid: pid, startSec: startSec, startUsec: 0), prompt: prompt)
        return granted ? passwordCopy : nil
    }

    /// An item starts and its child is running in process group `pgid`.
    func beginRunningItem(_ name: String, pgid: pid_t = 4242) {
        beginItem(name)
        childStarted(pgid: pgid)
    }
}

/// Verifier stub: accepts every peer (or returns a scripted identity) and records what it was asked.
final class StubVerifier: PeerVerifier, @unchecked Sendable {
    private let lock = NSLock()
    private var _pgids: [pid_t] = []
    private let identity: @Sendable () -> SudoIdentity?
    private let starts: @Sendable (Int32) -> (sec: Int64, usec: Int64)?

    init(identity: @escaping @Sendable () -> SudoIdentity? = { SudoIdentity(pid: 555, startSec: 1, startUsec: 1) },
         startTime: @escaping @Sendable (Int32) -> (sec: Int64, usec: Int64)? = { _ in nil }) {
        self.identity = identity
        self.starts = startTime
    }

    var pgidsAsked: [pid_t] { lock.withLock { _pgids } }

    func verify(clientFD: Int32, helperPath: String, sudoPGID: pid_t) -> SudoIdentity? {
        lock.withLock { _pgids.append(sudoPGID) }
        return identity()
    }
    func startTime(of pid: Int32) -> (sec: Int64, usec: Int64)? { starts(pid) }
}

/// Connects to the broker socket and keeps the connection open without sending anything.
func rawConnect(socketPath: String) -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(socketPath.utf8)
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
        for (i, b) in bytes.enumerated() { buf[i] = b }
        buf[bytes.count] = 0
    }
    let rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    if rc != 0 { close(fd); return nil }
    return fd
}

/// Runner stub that supports the hooks: `body` gets the options and decides what the "child" does.
final class OptionsStubRunner: CommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [Call] = []
    private let body: @Sendable (Call, RunOptions) async -> CommandResult
    init(_ body: @escaping @Sendable (Call, RunOptions) async -> CommandResult) { self.body = body }
    var calls: [Call] { lock.withLock { _calls } }
    func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval) async -> CommandResult {
        await run(executable: executable, arguments: arguments, environment: environment, timeout: timeout, options: RunOptions())
    }
    func run(executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval, options: RunOptions) async -> CommandResult {
        let call = Call(executable: executable, arguments: arguments)
        lock.withLock { _calls.append(call) }
        return await body(call, options)
    }
}

final class Mutable<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ v: T) { value = v }
    func set(_ v: T) { lock.withLock { value = v } }
    func get() -> T { lock.withLock { value } }
}

/// What the kernel reports as the path of a running `/bin/sh` process (macOS re-execs it as bash;
/// verified with proc_pidpath). A shell stands in for sudo in tests: the real kernel checks run,
/// only the expected parent path differs.
let shellPath = "/bin/bash"
