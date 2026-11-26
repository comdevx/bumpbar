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
