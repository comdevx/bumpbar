import BumpbarCore
import Foundation

// Manual owner test for the password broker (task 3). Not part of the automated suite.
// Runs `sudo -A -k /usr/bin/true` twice in ONE run: the owner types the real password once
// (macOS dialog), both items must succeed, then the logs are scanned for the password.
// Changes nothing on the system. Run:  swift run bumpbar-sudo-manual
// With `--brew-cask <token>` the first item is a real `brew reinstall --cask <token>` (same version;
// proves the path where Homebrew itself spawns sudo), the second is `sudo -A -k /usr/bin/true`.

/// Shows a native dialog with a hidden answer. Cancel (or any osascript error) returns nil.
final class DialogPrompter: PasswordPrompter, @unchecked Sendable {
    private let lock = NSLock()
    private var typed: [String] = []
    var everTyped: [String] { lock.withLock { typed } }
    private(set) var promptCount = 0

    func promptForPassword(item: String, wrongPassword: Bool, attempt: Int) async -> [UInt8]? {
        promptCount += 1
        let message = (wrongPassword ? "Wrong password, try again. " : "") + "Bumpbar needs your password to update: \(item)"
        let script = "display dialog \"\(message.replacingOccurrences(of: "\"", with: "'"))\" default answer \"\" with hidden answer with title \"Bumpbar\" buttons {\"Cancel\", \"OK\"} default button \"OK\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        guard let r = text.range(of: "text returned:") else { return nil }
        var pw = String(text[r.upperBound...])
        if pw.hasSuffix("\n") { pw.removeLast() }
        lock.withLock { typed.append(pw) }
        return Array(pw.utf8)
    }
}

let exeDir = (CommandLine.arguments[0] as NSString).deletingLastPathComponent
let askpass = (exeDir.isEmpty ? "." : exeDir) + "/bumpbar-askpass"
guard FileManager.default.isExecutableFile(atPath: askpass) else {
    print("bumpbar-askpass not found next to this binary (\(askpass)). Run `swift build` first.")
    exit(2)
}

let brewCask: String? = {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: "--brew-cask"), i + 1 < a.count else { return nil }
    let token = a[i + 1]
    guard NameValidator.isValidPackageName(token) else { print("invalid cask token"); exit(2) }
    return token
}()

let logDir = FileManager.default.temporaryDirectory.appendingPathComponent("bumpbar-manual-\(UUID().uuidString)")
let prompter = DialogPrompter()
let broker = PasswordBroker(prompter: prompter, askpassPath: askpass)
let runner = UpdateRunner(
    runner: ProcessRunner(),
    broker: broker,
    logStore: LogStore(directory: logDir),
    commandBuilder: { item in
        if let cask = brewCask, item.name == cask {
            return UpdateCommand(executable: "/opt/homebrew/bin/brew", arguments: ["reinstall", "--cask", cask])
        }
        return UpdateCommand(executable: "/usr/bin/sudo", arguments: ["-A", "-k", "/usr/bin/true"])
    }
)
let names = brewCask.map { [$0, "sudo-test-two"] } ?? ["sudo-test-one", "sudo-test-two"]
let items = names.map {
    UpdateItem(source: .homebrewCask, name: $0, currentVersion: "1", latestVersion: "2", needsPassword: true)
}
let summary = await runner.run(items: items)
var exitCode: Int32 = 0
for s in summary?.items ?? [] {
    print("\(s.item.name): \(s.status)")
    if s.status != ItemStatus.done { exitCode = 1 }
}
print("password prompts shown: \(prompter.promptCount) (expected 1)")
if prompter.promptCount != 1 { exitCode = 1 }

var leaked = false
for url in (try? FileManager.default.contentsOfDirectory(at: logDir, includingPropertiesForKeys: nil)) ?? [] {
    let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    for pw in prompter.everTyped where !pw.isEmpty && text.contains(pw) { leaked = true }
}
print("password found in logs: \(leaked ? "YES (BUG)" : "no")")
if leaked { exitCode = 1 }
print("broker wiped: \(!broker.isActive && !broker.hasCachedPassword)")
print("logs: \(logDir.path)")
exit(exitCode)
