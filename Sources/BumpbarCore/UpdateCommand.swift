import Foundation

public struct UpdateCommand: Equatable, Sendable {
    public let executable: String
    public let arguments: [String]

    public init(executable: String, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }

    /// Space-joined form for "Copy command". Every element passed the allowlist, so no quoting is needed.
    public var displayString: String { ([executable] + arguments).joined(separator: " ") }
}

public enum UpdateCommandError: Error, Equatable {
    case invalidName(String)
    case invalidVersion(String)
    case notifyOnly
    case noUpdateCommand
}

public enum UpdateCommandBuilder {
    public static let masPath = "/opt/homebrew/bin/mas"
    public static let sudoPath = "/usr/bin/sudo"

    /// argv for one item. Names and versions are re-validated here (defense in depth).
    /// Notify-only items are refused unless `allowNotifyOnly` (used for "Copy command"); `allowMajor` lifts the refusal
    /// for major npm/pnpm items only (a single-item run, D-013). macOS items never get a command.
    public static func command(for item: UpdateItem, allowNotifyOnly: Bool = false, allowMajor: Bool = false) throws -> UpdateCommand {
        if item.source == .macOS { throw UpdateCommandError.noUpdateCommand }
        if item.notifyOnly != nil && !allowNotifyOnly && !(allowMajor && item.notifyOnly == .major) {
            throw UpdateCommandError.notifyOnly
        }
        let name = item.name
        switch item.source {
        case .homebrewFormula:
            try checkName(name)
            return UpdateCommand(executable: "brew", arguments: ["upgrade", name])
        case .homebrewCask:
            try checkName(name)
            return UpdateCommand(executable: "brew", arguments: ["upgrade", "--cask", name])
        case .npm:
            try checkName(name)
            try checkVersion(item.latestVersion)
            return UpdateCommand(executable: "npm", arguments: ["install", "-g", "\(name)@\(item.latestVersion)"])
        case .pnpm:
            try checkName(name)
            try checkVersion(item.latestVersion)
            return UpdateCommand(executable: "pnpm", arguments: ["add", "-g", "\(name)@\(item.latestVersion)"])
        case .rustup:
            if name == "rustup" {
                return UpdateCommand(executable: "rustup", arguments: ["self", "update"])
            }
            try checkName(name)
            return UpdateCommand(executable: "rustup", arguments: ["update", rustChannel(name)])
        case .uv:
            try checkName(name)
            return UpdateCommand(executable: "uv", arguments: ["tool", "upgrade", name])
        case .appStore:
            guard NameValidator.isValidAdamID(name) else { throw UpdateCommandError.invalidName(name) }
            return UpdateCommand(executable: sudoPath, arguments: ["-A", masPath, "update", name])
        case .macOS:
            throw UpdateCommandError.noUpdateCommand
        }
    }

    /// `stable-aarch64-apple-darwin` -> `stable`; other toolchain names are used as they are.
    static func rustChannel(_ toolchain: String) -> String {
        for channel in ["stable", "beta", "nightly"] where toolchain == channel || toolchain.hasPrefix(channel + "-") {
            return channel
        }
        return toolchain
    }

    private static func checkName(_ n: String) throws {
        guard NameValidator.isValidPackageName(n) else { throw UpdateCommandError.invalidName(n) }
    }

    private static func checkVersion(_ v: String) throws {
        guard NameValidator.isValidVersion(v) else { throw UpdateCommandError.invalidVersion(v) }
    }
}
