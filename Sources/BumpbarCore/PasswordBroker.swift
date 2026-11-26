import Foundation

/// Asks the user for the admin password. The UI implements this (task 4); tests stub it.
public protocol PasswordPrompter: Sendable {
    /// `item` is the display name of the running item, `wrongPassword` is true when the previous
    /// answer was rejected, `attempt` counts requests of the same sudo process (1...3).
    /// Returns nil when the user cancels.
    func promptForPassword(item: String, wrongPassword: Bool, attempt: Int) async -> String?
}

/// Password state of one run.
public enum PasswordState: Equatable, Sendable {
    /// Prompting is allowed (a cached password may exist).
    case ready
    /// The user cancelled: no further prompts in this run.
    case cancelled
    /// Too many wrong passwords: no further prompts in this run.
    case failed
}

/// What the broker learned while one password item ran.
public enum PasswordItemOutcome: Equatable, Sendable {
    case normal
    case cancelled
    case tooManyWrong
}

public struct BrokerRequestRecord: Equatable, Sendable {
    public let pid: Int32
    public let attempt: Int
    public let wasWrongRetry: Bool
    /// A password was handed out (never the password itself).
    public let answered: Bool
}

public enum BrokerError: Error, Equatable {
    case alreadyActive
    case socketFailed(String)
}

private func zero(_ bytes: inout [UInt8]) {
    bytes.withUnsafeMutableBytes { if let base = $0.baseAddress { _ = memset_s(base, $0.count, 0, $0.count) } }
    bytes.removeAll()
}

/// In-app password broker. One run = `start()` ... `wipe()`.
///
/// While a run is active it listens on a Unix socket inside a private (0700) directory. `sudo`
/// starts the `bumpbar-askpass` helper, which asks the broker for the password.
///
/// Channel to the helper: Homebrew re-executes itself with a filtered environment
/// (`bin/brew`: only `HOMEBREW_*`, `SUDO_ASKPASS` and a fixed list survive), so extra
/// `BUMPBAR_*` variables never reach the helper when brew runs sudo. Socket directory and token
/// are therefore encoded in the path of `SUDO_ASKPASS`: a per-run symlink
/// `<run dir>/askpass-<token>` pointing at the helper binary. The helper reads its own `argv[0]`.
public final class PasswordBroker: @unchecked Sendable {
    public static let wireMagic = "BUMPBAR-ASKPASS 1"
    public static let linkPrefix = "askpass-"
    public static let socketName = "sock"

    private let prompter: PasswordPrompter
    private let askpassPath: String
    private let baseDirectory: String
    private let maxTries: Int
    private let allowedUID: uid_t

    private let lock = NSLock()
    private var active = false
    private var generation = 0
    private var token = ""
    private var runDirectory: String?
    private var listenFD: Int32 = -1
    private var password: [UInt8]?
    private var state: PasswordState = .ready
    private var currentItem = ""
    private var attemptsByPID: [Int32: Int] = [:]
    private var wrongCount = 0
    private var promptInFlight = false
    private var records: [BrokerRequestRecord] = []
    private var refused = 0

    public init(
        prompter: PasswordPrompter,
        askpassPath: String,
        baseDirectory: String = NSTemporaryDirectory(),
        maxTries: Int = 3,
        allowedUID: uid_t = geteuid()
    ) {
        self.prompter = prompter
        self.askpassPath = askpassPath
        self.baseDirectory = baseDirectory
        self.maxTries = maxTries
        self.allowedUID = allowedUID
    }

    deinit { wipe() }

    // MARK: Run lifecycle

    /// Opens the private directory, the socket and a fresh token. Resets the password state.
    public func start() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !active else { throw BrokerError.alreadyActive }
        var template = Array((baseDirectory.hasSuffix("/") ? baseDirectory : baseDirectory + "/").appending("bumpbar-XXXXXX").utf8CString)
        guard mkdtemp(&template) != nil else { throw BrokerError.socketFailed("mkdtemp: \(String(cString: strerror(errno)))") }
        let dir = String(decoding: template.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        chmod(dir, 0o700)

        var rng = SystemRandomNumberGenerator()   // cryptographically secure (getentropy-backed)
        let raw = (0..<32).map { _ in UInt8.random(in: 0...255, using: &rng) }
        let newToken = raw.map { String(format: "%02x", $0) }.joined()

        func fail(_ message: String) -> BrokerError {
            unlink(dir + "/" + Self.socketName)
            unlink(dir + "/" + Self.linkPrefix + newToken)
            rmdir(dir)
            return .socketFailed(message)
        }

        let socketPath = dir + "/" + Self.socketName
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw fail("socket: \(String(cString: strerror(errno)))") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count < capacity else { close(fd); throw fail("socket path too long") }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in pathBytes.enumerated() { buf[i] = b }
            buf[pathBytes.count] = 0
        }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else { let e = String(cString: strerror(errno)); close(fd); throw fail("bind: \(e)") }
        chmod(socketPath, 0o600)
        guard listen(fd, 8) == 0 else { let e = String(cString: strerror(errno)); close(fd); throw fail("listen: \(e)") }
        guard symlink(askpassPath, dir + "/" + Self.linkPrefix + newToken) == 0 else {
            let e = String(cString: strerror(errno)); close(fd); throw fail("symlink: \(e)")
        }

        active = true
        generation += 1
        token = newToken
        runDirectory = dir
        listenFD = fd
        state = .ready
        wrongCount = 0
        attemptsByPID = [:]
        records = []
        refused = 0
        promptInFlight = false
        let gen = generation
        let thread = Thread { [weak self] in self?.acceptLoop(fd: fd, generation: gen) }
        thread.name = "bumpbar-broker-accept"
        thread.start()
    }

    /// Environment additions for children of password items. Empty outside an active run.
    public var environment: [String: String] {
        lock.withLock {
            guard active, let dir = runDirectory else { return [:] }
            return ["SUDO_ASKPASS": dir + "/" + Self.linkPrefix + token]
        }
    }

    /// Ends the run: zeroes the password, invalidates the token, closes the socket, removes the directory.
    /// Safe to call repeatedly and from any thread (app quit, Stop, run end).
    public func wipe() {
        lock.lock()
        let dir = runDirectory
        let oldToken = token
        if var pw = password { zero(&pw) }
        password = nil
        active = false
        generation += 1
        token = ""
        runDirectory = nil
        listenFD = -1   // the accept thread owns and closes the descriptor
        currentItem = ""
        attemptsByPID = [:]
        lock.unlock()
        if let dir {
            unlink(dir + "/" + Self.socketName)
            unlink(dir + "/" + Self.linkPrefix + oldToken)
            rmdir(dir)
        }
    }

    // MARK: Item bracket (called by the runner)

    public func beginItem(_ name: String) {
        lock.withLock {
            currentItem = name
            attemptsByPID = [:]
        }
    }

    /// Closes the item. `success` = the item's command exited 0.
    public func endItem(success: Bool) -> PasswordItemOutcome {
        lock.withLock {
            let reachedLimit = attemptsByPID.values.contains { $0 >= maxTries }
            attemptsByPID = [:]
            currentItem = ""
            if success { return .normal }
            if state == .cancelled { return .cancelled }
            if state == .failed { return .tooManyWrong }
            if reachedLimit {
                // sudo gave up after its last allowed try: that answer was wrong too.
                wrongCount += 1
                if var pw = password { zero(&pw) }
                password = nil
                state = .failed
                return .tooManyWrong
            }
            return .normal
        }
    }

    public var passwordState: PasswordState { lock.withLock { state } }
    public var isActive: Bool { lock.withLock { active } }
    /// True while a password is held in memory.
    public var hasCachedPassword: Bool { lock.withLock { password != nil } }
    public var runDirectoryPath: String? { lock.withLock { runDirectory } }
    /// Requests that passed token and uid checks.
    public var requestRecords: [BrokerRequestRecord] { lock.withLock { records } }
    /// Connections refused (bad uid, bad token, inactive, malformed).
    public var refusedCount: Int { lock.withLock { refused } }

    // MARK: Decision logic

    private enum Decision {
        case refuse
        case reply([UInt8])
        case ask(item: String, wrong: Bool, attempt: Int, generation: Int)
    }

    private func record(_ pid: Int32, _ attempt: Int, _ retry: Bool, _ answered: Bool) {
        records.append(BrokerRequestRecord(pid: pid, attempt: attempt, wasWrongRetry: retry, answered: answered))
    }

    /// Synchronous first half of the rules (under the lock).
    private func decide(pid: Int32) -> Decision {
        lock.withLock {
            guard active, state == .ready, !promptInFlight else {
                refused += 1
                return .refuse
            }
            let attempt = (attemptsByPID[pid] ?? 0) + 1
            attemptsByPID[pid] = attempt
            let isRetry = attempt > 1   // same sudo process asking again = the last answer was wrong
            if isRetry {
                if var pw = password { zero(&pw) }
                password = nil
                wrongCount += 1
            }
            if wrongCount >= maxTries {
                state = .failed
                record(pid, attempt, isRetry, false)
                return .refuse
            }
            if let cached = password {
                record(pid, attempt, isRetry, true)
                return .reply(cached)
            }
            promptInFlight = true
            return .ask(item: currentItem, wrong: isRetry, attempt: attempt, generation: generation)
        }
    }

    /// Second half: store or refuse what the prompter returned.
    private func finish(pid: Int32, attempt: Int, retry: Bool, generation gen: Int, answer: String?) -> [UInt8]? {
        lock.withLock {
            promptInFlight = false
            guard active, gen == generation else { return nil }   // wiped while the prompt was open
            guard let answer else {
                state = .cancelled
                record(pid, attempt, retry, false)
                return nil
            }
            let bytes = Array(answer.utf8)
            if bytes.contains(10) || bytes.contains(0) {   // cannot travel over sudo's line protocol
                record(pid, attempt, retry, false)
                return nil
            }
            password = bytes
            record(pid, attempt, retry, true)
            return bytes
        }
    }

    /// Core rule set. Returns the password bytes, or nil to refuse (helper exits 1).
    func handleRequest(pid: Int32, prompt: String) async -> [UInt8]? {
        switch decide(pid: pid) {
        case .refuse: return nil
        case .reply(let pw): return pw
        case .ask(let item, let wrong, let attempt, let gen):
            let answer = await prompter.promptForPassword(item: item, wrongPassword: wrong, attempt: attempt)
            return finish(pid: pid, attempt: attempt, retry: wrong, generation: gen, answer: answer)
        }
    }

    // MARK: Socket

    private func isCurrent(_ generation: Int) -> Bool { lock.withLock { active && self.generation == generation } }

    private func acceptLoop(fd: Int32, generation: Int) {
        defer { close(fd) }
        while isCurrent(generation) {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let r = poll(&pfd, 1, 100)
            if r < 0 { if errno == EINTR { continue }; return }
            if r == 0 { continue }
            let client = accept(fd, nil, nil)
            if client < 0 { continue }
            DispatchQueue.global().async { [weak self] in self?.serve(client: client) }
        }
    }

    private func serve(client: Int32) {
        defer { close(client) }
        var one: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var peerUID: uid_t = 0
        var peerGID: gid_t = 0
        guard getpeereid(client, &peerUID, &peerGID) == 0, peerUID == allowedUID else { return refuse(client) }

        // Line 1 (magic, token, pid) is checked before anything else is read; line 2 is the prompt text.
        guard let first = Self.readLine(client),
              let parsed = Self.parseRequest(first + "\n"),
              tokenMatches(parsed.token) else { return refuse(client) }
        let promptLine = Self.readLine(client) ?? ""

        final class Box: @unchecked Sendable { var value: [UInt8]? }
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        let pid = parsed.pid, prompt = String(promptLine.prefix(200))
        Task.detached { [self] in
            box.value = await handleRequest(pid: pid, prompt: prompt)
            sem.signal()
        }
        sem.wait()

        if var pw = box.value {
            Self.writeAll(client, Array("OK\n".utf8) + pw)
            zero(&pw)
        } else {
            Self.writeAll(client, Array("NO\n".utf8))
        }
    }

    private func refuse(_ client: Int32) {
        lock.withLock { refused += 1 }
        Self.writeAll(client, Array("NO\n".utf8))
    }

    /// Constant-time comparison against the active token; false when no run is active.
    func tokenMatches(_ candidate: String) -> Bool {
        let expected: [UInt8] = lock.withLock { active ? Array(token.utf8) : [] }
        let given = Array(candidate.utf8)
        var diff = UInt8(truncatingIfNeeded: expected.count ^ given.count)
        let n = max(expected.count, given.count)
        for i in 0..<n {
            let a = i < expected.count ? expected[i] : 0
            let b = i < given.count ? given[i] : 0
            diff |= a ^ b
        }
        return diff == 0 && !expected.isEmpty
    }

    /// Reads one line (without the newline), at most 512 bytes. Nil on EOF/timeout before a newline.
    static func readLine(_ fd: Int32) -> String? {
        var line = [UInt8]()
        var byte: UInt8 = 0
        while line.count < 512 {
            let n = read(fd, &byte, 1)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return nil }
            if byte == 10 { return String(decoding: line, as: UTF8.self) }
            line.append(byte)
        }
        return nil
    }

    /// `BUMPBAR-ASKPASS 1 <token> <pid>\n<prompt>\n`
    static func parseRequest(_ text: String) -> (token: String, pid: Int32, prompt: String)? {
        let lines = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false)
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 4, "\(parts[0]) \(parts[1])" == wireMagic, let pid = Int32(parts[3]), pid > 0 else { return nil }
        let prompt = lines.count > 1 ? String(lines[1]) : ""
        return (String(parts[2]), pid, String(prompt.prefix(200)))
    }

    static func writeAll(_ fd: Int32, _ bytes: [UInt8]) {
        var sent = 0
        while sent < bytes.count {
            let n = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + sent, bytes.count - sent) }
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return }
            sent += n
        }
    }
}
