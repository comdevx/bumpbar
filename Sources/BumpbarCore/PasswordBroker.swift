import Foundation

/// Asks the user for the admin password. The UI implements this (task 4); tests stub it.
public protocol PasswordPrompter: Sendable {
    /// `item` is the display name of the running item, `wrongPassword` is true when the previous
    /// answer was rejected, `attempt` counts requests of the same sudo process (1...3).
    /// Returns the typed bytes (the broker zeroes the returned array right after copying it), or
    /// nil when the user cancels.
    func promptForPassword(item: String, wrongPassword: Bool, attempt: Int) async -> [UInt8]?
    /// The open prompt is obsolete (its item ended, Stop, run wiped): close the dialog. The
    /// pending `promptForPassword` call should return nil. Default: nothing to close.
    func dismissPrompt()
}

public extension PasswordPrompter {
    func dismissPrompt() {}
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

private func zero(_ bytes: inout [UInt8]?) {
    guard bytes != nil else { return }
    bytes!.withUnsafeMutableBytes { if let base = $0.baseAddress { _ = memset_s(base, $0.count, 0, $0.count) } }
    bytes = nil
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
///
/// The token is only an extra check (it is visible in `ps` and readable by the same user). A
/// request is served only when the kernel says the peer is the real helper binary, started by
/// `/usr/bin/sudo`, inside the process group of the child the runner is running right now for a
/// password item (see `PeerVerifier`).
/// One open prompt, resolvable exactly once by whichever comes first: the prompter's answer or the
/// broker's cancellation (item ended, run wiped). A prompter that ignores `dismissPrompt()` can
/// therefore never hold a request, a worker thread or a connection slot.
private final class PromptRace: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<[UInt8]?, Never>?
    private var done = false
    func arm(_ c: CheckedContinuation<[UInt8]?, Never>) { cont = c }
    /// True when this call decided the race. A losing answer is zeroed.
    @discardableResult
    func resolve(_ answer: inout [UInt8]?) -> Bool {
        let c: CheckedContinuation<[UInt8]?, Never>? = lock.withLock {
            if done { return nil }
            done = true
            defer { cont = nil }
            return cont
        }
        guard let c else { zero(&answer); return false }
        c.resume(returning: answer)
        return true
    }
    func cancel() { var none: [UInt8]? = nil; resolve(&none) }
}

public final class PasswordBroker: @unchecked Sendable {
    public static let wireMagic = "BUMPBAR-ASKPASS 1"
    public static let linkPrefix = "askpass-"
    public static let socketName = "sock"
    /// Longest password the broker holds (sudo itself stops far below this).
    static let bufferCapacity = 1024

    private let prompter: PasswordPrompter
    private let askpassPath: String
    private let baseDirectory: String
    private let maxTries: Int
    private let allowedUID: uid_t
    private let verifier: PeerVerifier
    private let maxConnections: Int

    private let lock = NSLock()
    private var active = false
    private var generation = 0          // run generation (accept thread)
    private var itemGeneration = 0      // changes whenever an item starts or ends, or the run is wiped
    private var token = ""
    private var runDirectory: String?
    private var listenFD: Int32 = -1
    /// The ONE buffer the password ever lives in (mlocked, zeroed in place).
    private let passwordBuffer: UnsafeMutableRawPointer
    private var passwordLength = 0
    private var hasPassword = false
    private var state: PasswordState = .ready
    private var currentItem = ""
    private var itemRunning = false
    private var childPGID: pid_t?
    private var attempts: [SudoIdentity: Int] = [:]
    private var sudoIdentities: Set<SudoIdentity> = []
    private var wrongCount = 0
    private var promptInFlight = false
    private var promptGeneration = 0
    private var promptRace: PromptRace?
    private var waiters: [CheckedContinuation<Bool, Never>] = []
    private var connections = 0
    private var records: [BrokerRequestRecord] = []
    private var refused = 0

    public init(
        prompter: PasswordPrompter,
        askpassPath: String,
        baseDirectory: String = NSTemporaryDirectory(),
        maxTries: Int = 3,
        allowedUID: uid_t = geteuid(),
        verifier: PeerVerifier = KernelPeerVerifier(),
        maxConnections: Int = 4
    ) {
        self.prompter = prompter
        // Absolute path: the per-run link lives in another directory, so a relative target would dangle.
        self.askpassPath = URL(fileURLWithPath: askpassPath).standardizedFileURL.path
        self.baseDirectory = baseDirectory
        self.maxTries = maxTries
        self.allowedUID = allowedUID
        self.verifier = verifier
        self.maxConnections = maxConnections
        passwordBuffer = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferCapacity, alignment: 16)
        memset(passwordBuffer, 0, Self.bufferCapacity)
        _ = mlock(passwordBuffer, Self.bufferCapacity)   // best effort: keep it out of swap
    }

    deinit {
        wipe()
        munlock(passwordBuffer, Self.bufferCapacity)
        passwordBuffer.deallocate()
    }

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
        guard FileManager.default.isExecutableFile(atPath: askpassPath) else {
            close(fd); throw fail("askpass helper not found at \(askpassPath)")
        }
        guard symlink(askpassPath, dir + "/" + Self.linkPrefix + newToken) == 0 else {
            let e = String(cString: strerror(errno)); close(fd); throw fail("symlink: \(e)")
        }

        active = true
        generation += 1
        itemGeneration += 1
        token = newToken
        runDirectory = dir
        listenFD = fd
        state = .ready
        wrongCount = 0
        attempts = [:]
        sudoIdentities = []
        itemRunning = false
        childPGID = nil
        records = []
        refused = 0
        connections = 0
        promptInFlight = false
        promptRace = nil
        zeroPassword()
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

    /// Ends the run: zeroes the password in place, invalidates the token, closes the socket, removes
    /// the directory, discards any open prompt. Safe to call repeatedly and from any thread (app
    /// quit, Stop, run end).
    public func wipe() {
        lock.lock()
        let dir = runDirectory
        let oldToken = token
        zeroPassword()
        active = false
        generation += 1
        itemGeneration += 1
        token = ""
        runDirectory = nil
        listenFD = -1   // the accept thread owns and closes the descriptor
        currentItem = ""
        itemRunning = false
        childPGID = nil
        attempts = [:]
        sudoIdentities = []
        let hadPrompt = promptInFlight
        promptInFlight = false
        let race = promptRace
        promptRace = nil
        let pending = waiters
        waiters = []
        lock.unlock()
        race?.cancel()
        for w in pending { w.resume(returning: false) }
        if hadPrompt { prompter.dismissPrompt() }
        if let dir {
            unlink(dir + "/" + Self.socketName)
            unlink(dir + "/" + Self.linkPrefix + oldToken)
            rmdir(dir)
        }
    }

    /// Zeroes the owned buffer in place (call with the lock held).
    private func zeroPassword() {
        _ = memset_s(passwordBuffer, Self.bufferCapacity, 0, Self.bufferCapacity)
        passwordLength = 0
        hasPassword = false
    }

    // MARK: Item bracket (called by the runner)

    /// A password item is about to start. Until `childStarted(pgid:)` no request is served.
    public func beginItem(_ name: String) {
        lock.withLock {
            currentItem = name
            attempts = [:]
            sudoIdentities = []
            itemRunning = true
            childPGID = nil
            itemGeneration += 1
        }
    }

    /// The runner spawned the item's child: its process group id (the child's pid).
    public func childStarted(pgid: pid_t) {
        lock.withLock { if itemRunning { childPGID = pgid } }
    }

    /// Closes the item. `success` = the item's command exited 0; `stderr` is its standard error
    /// (sudo's "N incorrect password attempt(s)" is what proves the last answer was wrong).
    public func endItem(success: Bool, stderr: String) -> PasswordItemOutcome {
        let (outcome, hadPrompt, pending, race): (PasswordItemOutcome, Bool, [CheckedContinuation<Bool, Never>], PromptRace?) = lock.withLock {
            let reachedLimit = attempts.values.contains { $0 >= maxTries }
            attempts = [:]
            sudoIdentities = []
            currentItem = ""
            itemRunning = false
            childPGID = nil
            itemGeneration += 1   // answers of this item's prompt are stale from now on
            let hadPrompt = promptInFlight
            promptInFlight = false
            let race = promptRace
            promptRace = nil
            let pending = waiters
            waiters = []
            let outcome: PasswordItemOutcome
            if success { outcome = .normal }
            else if state == .cancelled { outcome = .cancelled }
            else if state == .failed { outcome = .tooManyWrong }
            else if reachedLimit && stderr.contains("incorrect password attempt") {
                // sudo gave up after its last allowed try: that answer was wrong too.
                wrongCount += 1
                zeroPassword()
                state = .failed
                outcome = .tooManyWrong
            } else { outcome = .normal }
            return (outcome, hadPrompt, pending, race)
        }
        race?.cancel()
        for w in pending { w.resume(returning: false) }
        if hadPrompt { prompter.dismissPrompt() }
        return outcome
    }

    /// Timeout of a password item: SIGTERM to the sudo process(es) that asked for the password
    /// (sudo relays it to its root child; the runner cannot signal root processes itself).
    /// Returns true when at least one still-running, same-start-time sudo was signalled.
    public func terminateCurrentSudo() -> Bool {
        let ids = lock.withLock { Array(sudoIdentities) }
        var signalled = false
        for id in ids {
            guard let t = verifier.startTime(of: id.pid), t.sec == id.startSec, t.usec == id.startUsec else { continue }
            if kill(id.pid, SIGTERM) == 0 { signalled = true }
        }
        return signalled
    }

    public var passwordState: PasswordState { lock.withLock { state } }
    public var isActive: Bool { lock.withLock { active } }
    /// True while a password is held in memory.
    public var hasCachedPassword: Bool { lock.withLock { hasPassword } }
    public var runDirectoryPath: String? { lock.withLock { runDirectory } }
    /// Requests that passed the peer and token checks.
    public var requestRecords: [BrokerRequestRecord] { lock.withLock { records } }
    /// Connections refused (bad uid, bad peer, bad token, no item running, over the cap, malformed).
    public var refusedCount: Int { lock.withLock { refused } }
    /// Test hooks: admitted connections still open, and requests waiting for the open prompt (tests wait on these
    /// instead of sleeping for a fixed time).
    var openConnectionCount: Int { lock.withLock { connections } }
    var promptWaiterCount: Int { lock.withLock { waiters.count } }

    /// Test hook: the live buffer the password is stored in (not a copy).
    var ownedPasswordBuffer: UnsafeRawBufferPointer { UnsafeRawBufferPointer(start: passwordBuffer, count: Self.bufferCapacity) }
    /// Test hook: a copy of the held password.
    var passwordCopy: [UInt8]? { lock.withLock { hasPassword ? Array(UnsafeRawBufferPointer(start: passwordBuffer, count: passwordLength)) : nil } }

    // MARK: Decision logic

    private enum Decision {
        case refuse
        case reply
        case wait(generation: Int, attempt: Int, retry: Bool)
        case ask(item: String, wrong: Bool, attempt: Int, generation: Int)
    }

    private func record(_ pid: Int32, _ attempt: Int, _ retry: Bool, _ answered: Bool) {
        records.append(BrokerRequestRecord(pid: pid, attempt: attempt, wasWrongRetry: retry, answered: answered))
    }

    /// Synchronous first half of the rules (under the lock).
    private func decide(_ sudo: SudoIdentity) -> Decision {
        lock.withLock {
            guard active, itemRunning, state == .ready else {
                refused += 1
                return .refuse
            }
            sudoIdentities.insert(sudo)
            let attempt = (attempts[sudo] ?? 0) + 1
            attempts[sudo] = attempt
            let isRetry = attempt > 1   // same sudo process asking again = the last answer was wrong
            if isRetry {
                zeroPassword()
                wrongCount += 1
            }
            if wrongCount >= maxTries {
                state = .failed
                record(sudo.pid, attempt, isRetry, false)
                return .refuse
            }
            if hasPassword {
                record(sudo.pid, attempt, isRetry, true)
                return .reply
            }
            if promptInFlight { return .wait(generation: itemGeneration, attempt: attempt, retry: isRetry) }
            promptInFlight = true
            promptGeneration = itemGeneration
            return .ask(item: currentItem, wrong: isRetry, attempt: attempt, generation: itemGeneration)
        }
    }

    /// Waits for the one open prompt of this item. False when it was cancelled, discarded or never answered.
    private func joinPrompt(generation gen: Int) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            let immediate: Bool? = lock.withLock {
                if active, promptInFlight, promptGeneration == gen { waiters.append(cont); return nil }
                return active && itemGeneration == gen && hasPassword
            }
            if let immediate { cont.resume(returning: immediate) }
        }
    }

    /// Second half: store or refuse what the prompter returned. Always zeroes `answer`.
    private func finish(_ sudo: SudoIdentity, attempt: Int, retry: Bool, generation gen: Int, answer: inout [UInt8]?) -> Bool {
        defer { zero(&answer) }
        let (granted, pending): (Bool, [CheckedContinuation<Bool, Never>]) = lock.withLock {
            // An answer that arrives after its item ended (or after a wipe) belongs to nobody.
            guard active, itemGeneration == gen else { return (false, []) }
            promptInFlight = false
            let pending = waiters
            waiters = []
            guard let bytes = answer else {
                state = .cancelled
                record(sudo.pid, attempt, retry, false)
                return (false, pending)
            }
            if bytes.contains(10) || bytes.contains(0) || bytes.count > Self.bufferCapacity {   // cannot travel over sudo's line protocol
                record(sudo.pid, attempt, retry, false)
                return (false, pending)
            }
            bytes.withUnsafeBytes { if let base = $0.baseAddress, bytes.count > 0 { memcpy(passwordBuffer, base, bytes.count) } }
            passwordLength = bytes.count
            hasPassword = true
            record(sudo.pid, attempt, retry, true)
            return (true, pending)
        }
        for w in pending { w.resume(returning: granted) }
        return granted
    }

    /// Runs the prompt and returns its answer, or nil as soon as this item/run is cancelled,
    /// whether or not the prompter ever returns (it runs in its own task).
    private func askRacing(item: String, wrong: Bool, attempt: Int, generation gen: Int) async -> [UInt8]? {
        let race = PromptRace()
        let prompter = self.prompter
        return await withCheckedContinuation { (cont: CheckedContinuation<[UInt8]?, Never>) in
            race.arm(cont)
            let stale: Bool = lock.withLock {
                guard active, itemGeneration == gen else { return true }
                promptRace = race
                return false
            }
            if stale { race.cancel(); return }
            Task.detached {
                var answer = await prompter.promptForPassword(item: item, wrongPassword: wrong, attempt: attempt)
                race.resolve(&answer)
            }
        }
    }

    /// Core rule set. True = the password is held and may be sent to the helper (see `sendReply`).
    func handleRequestCore(sudo: SudoIdentity, prompt: String) async -> Bool {
        switch decide(sudo) {
        case .refuse: return false
        case .reply: return true
        case .wait(let gen, let attempt, let retry):
            let granted = await joinPrompt(generation: gen)
            lock.withLock { record(sudo.pid, attempt, retry, granted) }
            return granted
        case .ask(let item, let wrong, let attempt, let gen):
            var answer = await askRacing(item: item, wrong: wrong, attempt: attempt, generation: gen)
            return finish(sudo, attempt: attempt, retry: wrong, generation: gen, answer: &answer)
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
            // Cap on concurrent connections: extras are refused at once so they cannot tie up GCD threads.
            let admitted = lock.withLock { () -> Bool in
                if connections >= maxConnections { refused += 1; return false }
                connections += 1
                return true
            }
            if !admitted {
                var one: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                Self.refusal(client, drainMillis: 20)
                close(client)
                continue
            }
            // A thread of its own (at most `maxConnections` of them), so a busy GCD pool cannot starve a request.
            let worker = Thread { [weak self] in
                guard let self else { close(client); return }
                self.serve(client: client)
                self.lock.withLock { self.connections -= 1 }
            }
            worker.name = "bumpbar-broker-serve"
            worker.start()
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

        // No password item running (between items, safe items, after the run): nothing to serve, no prompt.
        guard let pgid = lock.withLock({ active && itemRunning ? childPGID : nil }) else { return refuse(client) }
        // The kernel tells who is calling; the message is never trusted for that.
        guard let sudo = verifier.verify(clientFD: client, helperPath: askpassPath, sudoPGID: pgid) else { return refuse(client) }

        // Line 1 (magic, token, ppid hint) is checked before anything else is read; line 2 is the prompt text.
        guard let first = Self.readLine(client),
              let parsed = Self.parseRequest(first + "\n"),
              tokenMatches(parsed.token) else { return refuse(client) }
        let promptLine = Self.readLine(client) ?? ""

        final class Box: @unchecked Sendable { var value = false }
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        let prompt = String(promptLine.prefix(200))
        Task.detached { [self] in
            box.value = await handleRequestCore(sudo: sudo, prompt: prompt)
            sem.signal()
        }
        sem.wait()
        sendReply(client, granted: box.value)
    }

    /// "OK\n" and the password go out as two writes straight from the owned buffer; no copy is made.
    private func sendReply(_ client: Int32, granted: Bool) {
        let sent: Bool = lock.withLock {
            guard granted, active, hasPassword else { return false }
            Self.writeAll(client, Array("OK\n".utf8))
            var done = 0
            while done < passwordLength {
                let n = write(client, passwordBuffer + done, passwordLength - done)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { break }
                done += n
            }
            return true
        }
        if !sent { Self.writeAll(client, Array("NO\n".utf8)) }
    }

    private func refuse(_ client: Int32) {
        lock.withLock { refused += 1 }
        Self.refusal(client, drainMillis: 200)
    }

    /// Answers NO and closes cleanly: closing with unread request bytes would send a reset that can
    /// discard the NO before the client reads it.
    static func refusal(_ client: Int32, drainMillis: Int) {
        writeAll(client, Array("NO\n".utf8))
        shutdown(client, SHUT_WR)
        var tv = timeval(tv_sec: 0, tv_usec: Int32(drainMillis * 1000))
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var buf = [UInt8](repeating: 0, count: 1024)
        var total = 0
        while total < 4096 {
            let n = read(client, &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { break }
            total += n
        }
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

    /// `BUMPBAR-ASKPASS 1 <token> <ppid>\n<prompt>\n` (the pid field is informational only).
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
