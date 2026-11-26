import Foundation

// sudo's askpass helper. Started by `sudo -A` through the per-run symlink
// `<run dir>/askpass-<token>`; the socket is `<run dir>/sock`. Both come from argv[0]
// (Homebrew filters the environment, so env vars cannot carry them).
// Success: password + "\n" on stdout, exit 0. Anything else: no output, exit 1.
// Nothing is ever logged or written to stderr.

signal(SIGPIPE, SIG_IGN)

func bail() -> Never { exit(1) }

let argv0 = CommandLine.arguments.first ?? ""
let linkName = (argv0 as NSString).lastPathComponent
let runDir = (argv0 as NSString).deletingLastPathComponent
guard linkName.hasPrefix("askpass-"), !runDir.isEmpty else { bail() }
let token = String(linkName.dropFirst("askpass-".count))
guard !token.isEmpty, !token.contains(" "), !token.contains("\n") else { bail() }

var prompt = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Password:"
prompt = String(prompt.map { $0 == "\n" || $0 == "\r" ? " " : $0 }.prefix(200))

let fd = socket(AF_UNIX, SOCK_STREAM, 0)
guard fd >= 0 else { bail() }
var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
let path = Array((runDir + "/sock").utf8)
guard path.count < MemoryLayout.size(ofValue: addr.sun_path) else { bail() }
withUnsafeMutableBytes(of: &addr.sun_path) { buf in
    for (i, b) in path.enumerated() { buf[i] = b }
    buf[path.count] = 0
}
let connected = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
}
guard connected == 0 else { bail() }

func writeAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
    var sent = 0
    while sent < bytes.count {
        let n = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + sent, bytes.count - sent) }
        if n < 0 && errno == EINTR { continue }
        if n <= 0 { return false }
        sent += n
    }
    return true
}

let request = "BUMPBAR-ASKPASS 1 \(token) \(getppid())\n\(prompt)\n"
guard writeAll(fd, Array(request.utf8)) else { bail() }

// The reply may take as long as the user needs to type; EOF (app gone) ends the wait.
// The password is read into ONE buffer, written from it, and the buffer is zeroed before exit.
let capacity = 4096
nonisolated(unsafe) let reply = UnsafeMutableRawPointer.allocate(byteCount: capacity + 1, alignment: 16)
memset(reply, 0, capacity + 1)
_ = mlock(reply, capacity + 1)

// Residual (accepted, same-user attacker): SIGTERM/SIGKILL while the password is in `reply`
// (read/write window) skips `finish()`, so the mlocked buffer is not zeroed by us; it stays
// until the kernel reaps the process and frees the pages.
func finish(_ code: Int32) -> Never {
    _ = memset_s(reply, capacity + 1, 0, capacity + 1)
    exit(code)
}

var total = 0
while total < capacity {
    let n = read(fd, reply + total, capacity - total)
    if n < 0 && errno == EINTR { continue }
    if n <= 0 { break }
    total += n
}
guard total >= 3, total < capacity else { finish(1) }
let bytes = reply.assumingMemoryBound(to: UInt8.self)
guard bytes[0] == 0x4F, bytes[1] == 0x4B, bytes[2] == 10 else { finish(1) }   // "OK\n"
bytes[total] = 10   // the password line ends with a newline (room: capacity + 1)
var done = 3
while done <= total {
    let n = write(1, reply + done, total + 1 - done)
    if n < 0 && errno == EINTR { continue }
    if n <= 0 { finish(1) }
    done += n
}
finish(0)
