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
var reply = [UInt8]()
var buf = [UInt8](repeating: 0, count: 1024)
while reply.count <= 4096 {
    let n = read(fd, &buf, buf.count)
    if n < 0 && errno == EINTR { continue }
    if n <= 0 { break }
    reply.append(contentsOf: buf[0..<n])
}
let ok: [UInt8] = Array("OK\n".utf8)
guard reply.count >= ok.count, Array(reply[0..<ok.count]) == ok else { bail() }
var out = Array(reply[ok.count...]) + [10]
let wrote = writeAll(1, out)
out.withUnsafeMutableBytes { if let b = $0.baseAddress { _ = memset_s(b, $0.count, 0, $0.count) } }
reply.withUnsafeMutableBytes { if let b = $0.baseAddress { _ = memset_s(b, $0.count, 0, $0.count) } }
exit(wrote ? 0 : 1)
