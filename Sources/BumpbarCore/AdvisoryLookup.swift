import Foundation

/// Adds security advisories to the items of a finished check (D-014). Runs after the source checks, inside the same
/// check; it never changes a source status and never throws. A lookup that could not finish (offline, 5xx, 403/429,
/// NVD failure or exhausted NVD budget, overall deadline) keeps the previous advisories of an unchanged item (same
/// installed and offered version), otherwise the item has none.
///
/// The requests run concurrently (bounded) under one overall deadline, so a slow server cannot hold the check open.
/// `AdvisoryFetching` implementations must honour task cancellation (the deadline cancels what is still running).
public struct AdvisoryLookup: Sendable {
    public let fetcher: any AdvisoryFetching
    /// NVD allows 5 requests per 30 s without a key: at most this many per check.
    public static let maxNVDLookups = 4
    public static let defaultDeadline: TimeInterval = 20
    public static let defaultConcurrency = 4

    public init(fetcher: any AdvisoryFetching) { self.fetcher = fetcher }

    /// Per-check shared state of the concurrent lookups.
    final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var nvdBudget = AdvisoryLookup.maxNVDLookups
        private var githubBlocked = false
        private var nvdBlocked = false
        /// False after the first GitHub failure of this check: no further GitHub request is issued.
        var githubAllowed: Bool { lock.withLock { !githubBlocked } }
        func blockGitHub() { lock.withLock { githubBlocked = true } }
        func blockNVD() { lock.withLock { nvdBlocked = true } }
        /// Takes one NVD request from the budget; false when none is left (or NVD rate limited us).
        func takeNVD() -> Bool { lock.withLock { guard nvdBudget > 0, !nvdBlocked else { return false }; nvdBudget -= 1; return true } }
    }

    struct UvOutcome: Sendable {
        /// nil: the lookup of the item failed as a whole.
        var advisories: [SecurityAdvisory]?
        /// Id lists of entries whose NVD severity could not be fetched (the matching previous advisory is carried).
        var incomplete: [[String]] = []
    }

    enum Job: Sendable {
        case npm([UpdateItem])
        case uv(UpdateItem)
        var key: String {
            switch self { case .npm: "npm-bulk"; case .uv(let i): i.id }
        }
    }

    enum Outcome: Sendable {
        case npm([String: [SecurityAdvisory]]?)
        case uv(UvOutcome)
    }

    private enum Event: Sendable {
        case job(String, Outcome)
        case deadline
        case timerStopped
    }

    public func enrich(_ results: [SourceResult], previous: [SourceResult],
                       deadline: TimeInterval = AdvisoryLookup.defaultDeadline,
                       maxConcurrent: Int = AdvisoryLookup.defaultConcurrency) async -> [SourceResult] {
        let previousItems = Dictionary(previous.flatMap(\.items).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        /// The previous version of an item when its installed and offered versions did not change.
        func unchangedPrevious(_ item: UpdateItem) -> UpdateItem? {
            guard let old = previousItems[item.id], old.currentVersion == item.currentVersion, old.latestVersion == item.latestVersion else { return nil }
            return old
        }
        func kept(_ item: UpdateItem) -> [SecurityAdvisory] { unchangedPrevious(item)?.advisories ?? [] }

        // One bulk request for every npm/pnpm item with an installed version; one job per uv item.
        let okItems = results.filter { $0.status == .ok }.flatMap(\.items)
        let npmItems = okItems.filter { ($0.source == .npm || $0.source == .pnpm) && $0.currentVersion != nil }
        var jobs: [Job] = npmItems.isEmpty ? [] : [.npm(npmItems)]
        jobs += okItems.filter { $0.source == .uv && $0.currentVersion != nil }.map { Job.uv($0) }
        let outcomes = await run(jobs, deadline: deadline, maxConcurrent: max(1, maxConcurrent))

        var npmFound: [String: [SecurityAdvisory]]?
        if case .npm(let found)? = outcomes["npm-bulk"] { npmFound = found }

        return results.map { result in
            guard result.status == .ok else { return result }
            let items: [UpdateItem] = result.items.map { item in
                guard item.currentVersion != nil else { return item }
                switch item.source {
                case .npm, .pnpm:
                    return item.withAdvisories(npmFound.map { $0[item.id] ?? [] } ?? kept(item))
                case .uv:
                    guard case .uv(let outcome)? = outcomes[item.id], var found = outcome.advisories else {
                        return item.withAdvisories(kept(item))
                    }
                    if !outcome.incomplete.isEmpty, let old = unchangedPrevious(item) {
                        found += old.advisories.filter { adv in outcome.incomplete.contains { !Set($0).isDisjoint(with: adv.ids) } }
                    }
                    return item.withAdvisories(Array(SecurityAdvisory.deduplicated(found).prefix(AdvisoryParsers.maxAdvisoriesPerItem)))
                default:
                    return item
                }
            }
            return SourceResult(target: result.target, status: result.status, items: items, issues: result.issues)
        }
    }

    /// Runs the jobs `maxConcurrent` at a time until done or the deadline passes; jobs that did not finish have no outcome.
    private func run(_ jobs: [Job], deadline: TimeInterval, maxConcurrent: Int) async -> [String: Outcome] {
        guard !jobs.isEmpty else { return [:] }
        let state = State()
        var outcomes: [String: Outcome] = [:]
        await withTaskGroup(of: Event.self) { group in
            group.addTask {
                do { try await Task.sleep(for: .seconds(deadline)); return .deadline } catch { return .timerStopped }
            }
            var next = 0, running = 0, expired = false
            func startMore() {
                while !expired, running < maxConcurrent, next < jobs.count {
                    let job = jobs[next]; next += 1; running += 1
                    group.addTask { .job(job.key, await self.execute(job, state)) }
                }
            }
            startMore()
            for await event in group {
                switch event {
                case .job(let key, let outcome):
                    outcomes[key] = outcome
                    running -= 1
                    startMore()
                    if running == 0 { group.cancelAll() }
                case .deadline:
                    expired = true
                    AdvisoryPolicy.log.debug("advisory lookup deadline reached")
                    group.cancelAll()
                case .timerStopped:
                    break
                }
            }
        }
        return outcomes
    }

    private func execute(_ job: Job, _ state: State) async -> Outcome {
        switch job {
        case .npm(let items): .npm(await lookupNpm(items))
        case .uv(let item): .uv(await lookupUv(item, installed: item.currentVersion ?? "", state: state))
        }
    }

    // MARK: npm / pnpm

    /// item id -> advisories; nil when the request failed.
    func lookupNpm(_ items: [UpdateItem]) async -> [String: [SecurityAdvisory]]? {
        var body: [String: [String]] = [:]
        for item in items {
            guard let v = item.currentVersion, NameValidator.isValidPackageName(item.name), NameValidator.isValidVersion(v) else { continue }
            if !(body[item.name]?.contains(v) ?? false) { body[item.name, default: []].append(v) }
        }
        guard !body.isEmpty else { return [:] }
        let data: Data
        do { data = try await fetcher.fetch(.npmBulk(body)) } catch {
            AdvisoryPolicy.log.debug("npm advisory lookup failed: \(String(describing: error), privacy: .public)")
            return nil
        }
        guard let parsed = AdvisoryParsers.parseNpmBulk(data) else {
            AdvisoryPolicy.log.debug("npm advisory lookup: unreadable response")
            return nil
        }
        var out: [String: [SecurityAdvisory]] = [:]
        for item in items {
            guard let installed = item.currentVersion else { continue }
            let found: [SecurityAdvisory] = (parsed[item.name] ?? []).compactMap { a in
                guard AdvisoryPolicy.npmEarnsBadge(range: a.vulnerableVersions, installed: installed, offered: item.latestVersion, severity: a.severity),
                      let severity = a.severity, let ghsa = a.ghsa else {
                    return nil
                }
                return SecurityAdvisory(ids: [ghsa], severity: severity, summary: a.title)
            }
            out[item.id] = SecurityAdvisory.deduplicated(found)
        }
        return out
    }

    // MARK: uv

    /// PEP 503 normalisation, so `Foo_Bar` and `foo-bar` are the same project.
    static func normalized(_ name: String) -> String {
        var out = "", lastDash = false
        for ch in name.lowercased() {
            if ch == "-" || ch == "_" || ch == "." { if !lastDash { out.append("-") }; lastDash = true } else { out.append(ch); lastDash = false }
        }
        return out
    }

    func lookupUv(_ item: UpdateItem, installed: String, state: State) async -> UvOutcome {
        let failed = UvOutcome(advisories: nil)
        guard NameValidator.isValidPyPIName(item.name), NameValidator.isValidVersion(installed), state.githubAllowed else { return failed }
        let github: [AdvisoryParsers.GitHubAdvisory]
        let pypi: [AdvisoryParsers.PyPIVulnerability]
        do {
            let githubData: Data
            do { githubData = try await fetcher.fetch(.githubPip(name: item.name, version: installed)) } catch {
                // 403/429 or an outage: the remaining uv items of this check keep their previous advisories.
                state.blockGitHub()
                throw error
            }
            guard let g = AdvisoryParsers.parseGitHub(githubData),
                  let p = AdvisoryParsers.parsePyPI(try await fetcher.fetch(.pypiVersion(name: item.name, version: installed)))
            else { return failed }
            github = g; pypi = p
        } catch {
            AdvisoryPolicy.log.debug("uv advisory lookup failed for \(item.name, privacy: .public): \(String(describing: error), privacy: .public)")
            return failed
        }
        let project = Self.normalized(item.name)
        var found: [SecurityAdvisory] = []
        var incomplete: [[String]] = []
        // Every id GitHub returned, badge or not: those vulnerabilities are decided by GitHub's data.
        var githubIDs = Set<String>()

        for a in github {
            let ids = [a.ghsa, a.cve].compactMap { $0 }
            githubIDs.formUnion(ids)
            // Only pip entries of the queried package count (GitHub lists several packages and ecosystems per advisory).
            let ranges = a.ranges.filter { $0.ecosystem.lowercased() == "pip" && Self.normalized($0.package) == project }.map(\.range)
            guard !ranges.isEmpty, let severity = a.severity,
                  AdvisoryPolicy.pypiEarnsBadge(ranges: ranges, installed: installed, offered: item.latestVersion,
                                                severity: severity, withdrawn: a.withdrawn),
                  let adv = SecurityAdvisory(ids: ids, severity: severity, summary: a.summary) else { continue }
            found.append(adv)
        }

        // PyPI cross-check: an entry with no GHSA alias that GitHub did not return has no severity on PyPI; ask NVD.
        for v in pypi where !v.withdrawn {
            guard Set(v.ids).isDisjoint(with: githubIDs),
                  !v.ids.contains(where: { AdvisoryID.kind(of: $0) == .ghsa }),
                  let cve = v.ids.first(where: { AdvisoryID.kind(of: $0) == .cve }) else { continue }
            // The version rule first (with the best possible severity): NVD requests are only spent on entries that
            // could earn a badge at all.
            guard AdvisoryPolicy.pypiFixedEarnsBadge(fixedIn: v.fixedIn, installed: installed, offered: item.latestVersion, severity: .high) else { continue }
            guard state.takeNVD() else { incomplete.append(v.ids); continue }
            let data: Data
            do { data = try await fetcher.fetch(.nvd(cve: cve)) } catch {
                if error as? AdvisoryFetchError == .rateLimited { state.blockNVD() }
                AdvisoryPolicy.log.debug("nvd lookup failed for \(cve, privacy: .public): \(String(describing: error), privacy: .public)")
                incomplete.append(v.ids)      // not "no severity": the answer is unknown, keep what was known before
                continue
            }
            guard let severity = AdvisoryParsers.parseNVDSeverity(data) else {
                AdvisoryPolicy.log.debug("nvd answered without usable severity for \(cve, privacy: .public)")
                continue                       // NVD answered, no usable metrics: no badge
            }
            guard AdvisoryPolicy.pypiFixedEarnsBadge(fixedIn: v.fixedIn, installed: installed, offered: item.latestVersion, severity: severity),
                  let adv = SecurityAdvisory(ids: v.ids, severity: severity, summary: v.summary) else { continue }
            found.append(adv)
        }
        return UvOutcome(advisories: found, incomplete: incomplete)
    }
}
