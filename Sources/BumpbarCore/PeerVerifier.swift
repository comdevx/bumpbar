import Darwin
import Foundation

/// A sudo process, identified by pid AND start time so a reused pid is a different identity.
public struct SudoIdentity: Hashable, Sendable {
    public let pid: Int32
    public let startSec: Int64
    public let startUsec: Int64

    public init(pid: Int32, startSec: Int64, startUsec: Int64) {
        self.pid = pid
        self.startSec = startSec
        self.startUsec = startUsec
    }
}

/// Decides whether the process on the other end of an accepted socket is the real askpass helper,
/// started by the real `sudo`, which belongs to the child the runner is currently running.
/// Everything is read from the kernel; nothing the client sends is trusted.
public protocol PeerVerifier: Sendable {
    /// The sudo process behind the connected helper, or nil when the peer is not acceptable.
    func verify(clientFD: Int32, helperPath: String, sudoPGID: pid_t) -> SudoIdentity?
    /// Start time of a live process; nil when it is gone.
    func startTime(of pid: Int32) -> (sec: Int64, usec: Int64)?
}

/// The pure rule set, separated from the kernel reads so each rule is testable on its own.
enum PeerRules {
    static func realPath(_ path: String) -> String {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        guard realpath(path, &buf) != nil else { return path }
        return String(cString: buf)
    }

    static func accepts(peerPath: String?, helperPath: String, parentPath: String?, sudoPath: String,
                        parentPGID: pid_t, expectedPGID: pid_t, descendsFromLeader: Bool) -> Bool {
        // 1. The peer binary is our helper (symlinks resolved on both sides).
        guard let peerPath, realPath(peerPath) == realPath(helperPath) else { return false }
        // 2. Its parent is sudo.
        guard let parentPath, realPath(parentPath) == realPath(sudoPath) else { return false }
        // 3. That sudo belongs to the process group of the child the runner is running.
        guard expectedPGID > 1 && parentPGID == expectedPGID else { return false }
        // 4. Group membership alone is not enough (any same-user process can setpgid into the group):
        //    sudo must descend from the group leader, the child the runner spawned.
        return descendsFromLeader
    }

    /// True when `pid` is the leader or reaches it by following parent links (at most `maxDepth`
    /// steps; stops at pid <= 1 or a process the kernel no longer knows).
    static func descends(from pid: pid_t, toLeader leader: pid_t, maxDepth: Int = 16, parentOf: (pid_t) -> pid_t?) -> Bool {
        guard leader > 1 else { return false }
        var cur = pid
        for _ in 0..<maxDepth {
            if cur == leader { return true }
            guard cur > 1, let next = parentOf(cur) else { return false }
            cur = next
        }
        return false
    }
}

/// What the kernel says about one process.
struct ProcSnapshot {
    let pid: Int32
    let ppid: Int32
    let pgid: Int32
    let startSec: Int64
    let startUsec: Int64
    let path: String?

    /// ppid, pgid and start time come from `sysctl(KERN_PROC_PID)`: unlike `proc_pidinfo(PROC_PIDTBSDINFO)`
    /// it also works for root-owned processes, and sudo is one (setuid root). The path comes from
    /// `proc_pidpath`, which does work for sudo.
    static func read(_ pid: Int32) -> ProcSnapshot? {
        guard pid > 0 else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var kp = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &kp, &size, nil, 0) == 0, size > 0, kp.kp_proc.p_pid == pid else { return nil }
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        let path: String? = n > 0 ? String(cString: buf) : nil
        return ProcSnapshot(pid: pid, ppid: kp.kp_eproc.e_ppid, pgid: kp.kp_eproc.e_pgid,
                            startSec: Int64(kp.kp_proc.p_starttime.tv_sec), startUsec: Int64(kp.kp_proc.p_starttime.tv_usec), path: path)
    }
}

/// Real verifier. `sudoPath` is a parameter only so tests can stand a shell in for sudo.
public struct KernelPeerVerifier: PeerVerifier {
    public let sudoPath: String

    public init(sudoPath: String = "/usr/bin/sudo") { self.sudoPath = sudoPath }

    public func verify(clientFD: Int32, helperPath: String, sudoPGID: pid_t) -> SudoIdentity? {
        var pid: pid_t = 0
        var len = socklen_t(MemoryLayout<pid_t>.size)
        // The peer pid comes from the socket, never from the message.
        guard getsockopt(clientFD, SOL_LOCAL, LOCAL_PEERPID, &pid, &len) == 0, pid > 0,
              let peer = ProcSnapshot.read(pid), peer.ppid > 1,
              let parent = ProcSnapshot.read(peer.ppid) else { return nil }
        let descends = PeerRules.descends(from: parent.pid, toLeader: sudoPGID) { ProcSnapshot.read($0)?.ppid }
        guard PeerRules.accepts(peerPath: peer.path, helperPath: helperPath, parentPath: parent.path,
                                sudoPath: sudoPath, parentPGID: parent.pgid, expectedPGID: sudoPGID,
                                descendsFromLeader: descends) else { return nil }
        return SudoIdentity(pid: parent.pid, startSec: parent.startSec, startUsec: parent.startUsec)
    }

    public func startTime(of pid: Int32) -> (sec: Int64, usec: Int64)? {
        ProcSnapshot.read(pid).map { ($0.startSec, $0.startUsec) }
    }
}
