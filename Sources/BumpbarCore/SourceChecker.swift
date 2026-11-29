import Foundation

/// Runs the read-only check commands and turns their output into `SourceResult`s.
public struct SourceChecker: Sendable {
    public struct Timeouts: Sendable {
        public var check: TimeInterval = 90
        public var caskInfo: TimeInterval = 60
        public var brewUpdate: TimeInterval = 180
        public var softwareUpdate: TimeInterval = 180
        public var pypi: TimeInterval = 30
        public init() {}
    }

    public let runner: any CommandRunner
    public let environment: [String: String]
    public let homeDirectory: String
    /// Injected so tests do not touch /Applications.
    public let fileExists: @Sendable (String) -> Bool
    /// Run `brew update` once before `brew outdated` (the plan's check sequence).
    public let refreshHomebrewIndex: Bool
    public let timeouts: Timeouts

    public init(
        runner: any CommandRunner,
        environment: [String: String] = BumpbarEnvironment.standard(),
        homeDirectory: String = NSHomeDirectory(),
        fileExists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        refreshHomebrewIndex: Bool = true,
        timeouts: Timeouts = Timeouts()
    ) {
        self.runner = runner
        self.environment = environment
        self.homeDirectory = homeDirectory
        self.fileExists = fileExists
        self.refreshHomebrewIndex = refreshHomebrewIndex
        self.timeouts = timeouts
    }

    // MARK: - Argv of the check commands (kept as data so tests can assert on them)

    public static let brewOutdatedArguments = ["outdated", "--json=v2"]
    public static func brewCaskInfoArguments(token: String) -> [String] { ["info", "--cask", "--json=v2", token] }
    public static let masOutdatedArguments = ["outdated", "--json"]
    public static let npmOutdatedArguments = ["outdated", "-g", "--json"]
    public static let pnpmOutdatedArguments = ["outdated", "-g", "--format", "json"]
    public static let rustupCheckArguments = ["check"]
    public static let uvToolListArguments = ["tool", "list"]
    public static let softwareUpdateArguments = ["-l"]
    public static func pypiArguments(name: String) -> [String] {
        ["-sS", "-f", "--max-time", "25", "https://pypi.org/pypi/\(name)/json"]
    }

    // MARK: - Entry points

    /// Checks sequentially (one job at a time); a failing source never hides the others.
    /// `started` is awaited right before each target runs (the UI shows "Checking npm… · 3 of 7").
    public func checkAll(_ targets: [CheckTarget] = CheckTarget.allCases,
                         started: @Sendable (CheckTarget) async -> Void = { _ in }) async -> [SourceResult] {
        var results: [SourceResult] = []
        for t in targets {
            await started(t)
            results.append(await check(t))
        }
        return results
    }

    public func check(_ target: CheckTarget) async -> SourceResult {
        switch target {
        case .homebrew: await checkHomebrew()
        case .appStore: await checkAppStore()
        case .npm: await checkNpm(.npm)
        case .pnpm: await checkNpm(.pnpm)
        case .rustup: await checkRustup()
        case .uv: await checkUv()
        case .macOS: await checkMacOS()
        }
    }

    // MARK: - Helpers

    private func exec(_ exe: String, _ args: [String], _ timeout: TimeInterval) async -> CommandResult {
        await runner.run(executable: exe, arguments: args, environment: environment, timeout: timeout)
    }

    /// nil when the result is acceptable; otherwise the failing SourceResult.
    private func failure(_ target: CheckTarget, _ r: CommandResult, tool: String, okCodes: Set<Int32> = [0]) -> SourceResult? {
        if r.notFound { return SourceResult(target: target, status: .toolMissing) }
        if r.timedOut { return .failed(target, "\(tool) timed out") }
        if !okCodes.contains(r.exitCode) {
            return .failed(target, "\(tool) exited with \(r.exitCode): \(Self.tail(r.stderr.isEmpty ? r.stdout : r.stderr))")
        }
        return nil
    }

    static func tail(_ s: String, limit: Int = 300) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > limit ? "..." + t.suffix(limit) : t
    }

    /// Splits items into valid ones and issues for names that fail the allowlist.
    private func validated(_ items: [UpdateItem]) -> (items: [UpdateItem], issues: [CheckIssue]) {
        var ok: [UpdateItem] = []
        var issues: [CheckIssue] = []
        for item in items {
            let valid = item.source == .appStore
                ? NameValidator.isValidAdamID(item.name)
                : (item.source == .macOS || NameValidator.isValidPackageName(item.name))
            // Only npm/pnpm put the version into argv (`name@latest`).
            let versionOK = (item.source != .npm && item.source != .pnpm) || NameValidator.isValidVersion(item.latestVersion)
            if valid && versionOK {
                ok.append(item)
            } else {
                issues.append(CheckIssue(subject: Self.printable(item.name), message: "Rejected: name or version contains characters that are not allowed"))
            }
        }
        return (ok, issues)
    }

    static func printable(_ s: String) -> String {
        String(s.unicodeScalars.map { $0.value < 32 || $0.value == 127 ? "?" : Character($0) })
    }

    // MARK: - Homebrew

    func checkHomebrew() async -> SourceResult {
        if refreshHomebrewIndex {
            let u = await exec("brew", ["update"], timeouts.brewUpdate)
            if u.notFound { return SourceResult(target: .homebrew, status: .toolMissing) }
            // A failed update (offline) is not fatal: outdated still reports from the old index.
        }
        let r = await exec("brew", Self.brewOutdatedArguments, timeouts.check)
        if let f = failure(.homebrew, r, tool: "brew outdated") { return f }
        let outdated: [HomebrewParser.Outdated]
        do { outdated = try HomebrewParser.parseOutdated(r.stdout) } catch {
            return .failed(.homebrew, error.localizedDescription)
        }

        var items: [UpdateItem] = []
        var issues: [CheckIssue] = []
        for entry in outdated {
            guard NameValidator.isValidPackageName(entry.name) else {
                issues.append(CheckIssue(subject: Self.printable(entry.name), message: "Rejected: name contains characters that are not allowed"))
                continue
            }
            if !entry.isCask {
                items.append(UpdateItem(
                    source: .homebrewFormula, name: entry.name,
                    currentVersion: entry.currentVersion, latestVersion: entry.latestVersion))
                continue
            }
            // One token per call: one broken cask must not hide the rest.
            let info = await exec("brew", Self.brewCaskInfoArguments(token: entry.name), timeouts.caskInfo)
            if info.timedOut || info.exitCode != 0 {
                let why = info.timedOut ? "timed out" : Self.tail(info.stderr.split(whereSeparator: \.isNewline).first.map(String.init) ?? "exit \(info.exitCode)")
                issues.append(CheckIssue(subject: entry.name, message: "brew info failed: \(why)"))
                continue
            }
            let cask: HomebrewParser.CaskInfo
            do { cask = try HomebrewParser.parseCaskInfo(info.stdout) } catch {
                issues.append(CheckIssue(subject: entry.name, message: error.localizedDescription))
                continue
            }
            if isStale(cask) { continue }
            items.append(UpdateItem(
                source: .homebrewCask, name: entry.name,
                currentVersion: entry.currentVersion, latestVersion: entry.latestVersion,
                needsPassword: cask.needsPassword))
        }
        return SourceResult(target: .homebrew, items: items, issues: issues)
    }

    /// Stale record: the cask has `app` artifacts and none of them exists in /Applications or ~/Applications.
    func isStale(_ cask: HomebrewParser.CaskInfo) -> Bool {
        guard !cask.appNames.isEmpty else { return false }
        let dirs = ["/Applications", "\(homeDirectory)/Applications"]
        return !cask.appNames.contains { app in dirs.contains { fileExists("\($0)/\(app)") } }
    }

    // MARK: - App Store

    func checkAppStore() async -> SourceResult {
        let r = await exec("mas", Self.masOutdatedArguments, timeouts.check)
        if let f = failure(.appStore, r, tool: "mas outdated") { return f }
        do {
            let v = validated(try MasParser.parse(r.stdout))
            return SourceResult(target: .appStore, items: v.items, issues: v.issues)
        } catch { return .failed(.appStore, error.localizedDescription) }
    }

    // MARK: - npm / pnpm

    func checkNpm(_ source: UpdateSource) async -> SourceResult {
        let target: CheckTarget = source == .npm ? .npm : .pnpm
        let tool = source == .npm ? "npm" : "pnpm"
        let args = source == .npm ? Self.npmOutdatedArguments : Self.pnpmOutdatedArguments
        let r = await exec(tool, args, timeouts.check)
        // Exit 1 means "something is outdated" for both tools.
        if let f = failure(target, r, tool: "\(tool) outdated", okCodes: [0, 1]) { return f }
        do {
            let v = validated(try NpmParser.parse(r.stdout, source: source))
            return SourceResult(target: target, items: v.items, issues: v.issues)
        } catch {
            return .failed(target, "\(tool): \(error.localizedDescription) (exit \(r.exitCode): \(Self.tail(r.stderr)))")
        }
    }

    // MARK: - Rust

    func checkRustup() async -> SourceResult {
        let r = await exec("rustup", Self.rustupCheckArguments, timeouts.check)
        // `rustup check` exits 100 when updates are available.
        if let f = failure(.rustup, r, tool: "rustup check", okCodes: [0, 100]) { return f }
        let v = validated(RustupParser.parse(r.stdout + "\n" + r.stderr))
        return SourceResult(target: .rustup, items: v.items, issues: v.issues)
    }

    // MARK: - uv

    func checkUv() async -> SourceResult {
        let r = await exec("uv", Self.uvToolListArguments, timeouts.check)
        if let f = failure(.uv, r, tool: "uv tool list") { return f }
        var items: [UpdateItem] = []
        var issues: [CheckIssue] = []
        for tool in UvParser.parseList(r.stdout) {
            guard NameValidator.isValidPyPIName(tool.name) else {
                issues.append(CheckIssue(subject: Self.printable(tool.name), message: "Rejected: name contains characters that are not allowed"))
                continue
            }
            let p = await exec("curl", Self.pypiArguments(name: tool.name), timeouts.pypi)
            if p.notFound || p.timedOut || p.exitCode != 0 {
                issues.append(CheckIssue(subject: tool.name, message: "PyPI lookup failed: \(p.timedOut ? "timed out" : Self.tail(p.stderr))"))
                continue
            }
            do {
                let latest = try UvParser.parsePyPILatest(p.stdout)
                if VersionPolicy.isUpdateAvailable(current: tool.version, latest: latest) {
                    items.append(UpdateItem(source: .uv, name: tool.name, currentVersion: tool.version, latestVersion: latest))
                }
            } catch {
                issues.append(CheckIssue(subject: tool.name, message: error.localizedDescription))
            }
        }
        return SourceResult(target: .uv, items: items, issues: issues)
    }

    // MARK: - macOS

    func checkMacOS() async -> SourceResult {
        let r = await exec("/usr/sbin/softwareupdate", Self.softwareUpdateArguments, timeouts.softwareUpdate)
        if let f = failure(.macOS, r, tool: "softwareupdate -l") { return f }
        // The list goes to stdout on current macOS; older releases printed it on stderr.
        let items = SoftwareUpdateParser.parse(r.stdout + "\n" + r.stderr)
        return SourceResult(target: .macOS, items: items)
    }
}
