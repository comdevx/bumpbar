import Foundation
import Testing
@testable import BumpbarCore

@Suite("Update command builder")
struct UpdateCommandTests {
    private func cmd(_ item: UpdateItem) throws -> [String] {
        let c = try UpdateCommandBuilder.command(for: item)
        return [c.executable] + c.arguments
    }

    @Test func perSource() throws {
        #expect(try cmd(makeItem(.homebrewFormula, "gh")) == ["brew", "upgrade", "gh"])
        #expect(try cmd(makeItem(.homebrewCask, "tiled")) == ["brew", "upgrade", "--cask", "tiled"])
        #expect(try cmd(makeItem(.npm, "@playwright/mcp", latest: "0.0.86")) == ["npm", "install", "-g", "@playwright/mcp@0.0.86"])
        #expect(try cmd(makeItem(.pnpm, "pnpm", latest: "9.15.0")) == ["pnpm", "add", "-g", "pnpm@9.15.0"])
        #expect(try cmd(makeItem(.rustup, "stable-aarch64-apple-darwin")) == ["rustup", "update", "stable"])
        #expect(try cmd(makeItem(.rustup, "nightly-aarch64-apple-darwin")) == ["rustup", "update", "nightly"])
        #expect(try cmd(makeItem(.rustup, "rustup")) == ["rustup", "self", "update"])
        #expect(try cmd(makeItem(.uv, "nano-pdf")) == ["uv", "tool", "upgrade", "nano-pdf"])
        #expect(try cmd(makeItem(.appStore, "1356178125", password: true)) == ["/usr/bin/sudo", "-A", "/opt/homebrew/bin/mas", "update", "1356178125"])
    }

    @Test func macOSHasNoCommand() {
        #expect(throws: UpdateCommandError.noUpdateCommand) { try UpdateCommandBuilder.command(for: makeItem(.macOS, "x", notify: .macOS)) }
    }

    @Test func majorItemsRefusedUnlessCopying() throws {
        let major = makeItem(.npm, "@nestjs/cli", notify: .major, current: "9.1.8", latest: "12.0.15")
        #expect(throws: UpdateCommandError.notifyOnly) { try UpdateCommandBuilder.command(for: major) }
        let copy = try UpdateCommandBuilder.command(for: major, allowNotifyOnly: true)
        #expect(copy.displayString == "npm install -g @nestjs/cli@12.0.15")
    }

    @Test func allowMajorBuildsMajorNpmButNeverMacOS() throws {
        let major = makeItem(.npm, "next", notify: .major, current: "13.1.2", latest: "16.4.6")
        let c = try UpdateCommandBuilder.command(for: major, allowMajor: true)
        #expect(c.displayString == "npm install -g next@16.4.6")
        let mac = makeItem(.macOS, "Tahoe", notify: .macOS)
        #expect(throws: UpdateCommandError.noUpdateCommand) { try UpdateCommandBuilder.command(for: mac, allowMajor: true) }
        #expect(throws: UpdateCommandError.noUpdateCommand) { try UpdateCommandBuilder.command(for: mac, allowNotifyOnly: true, allowMajor: true) }
        // A hostile major name is still refused.
        #expect(throws: UpdateCommandError.self) { try UpdateCommandBuilder.command(for: makeItem(.npm, ";rm -rf ~", notify: .major), allowMajor: true) }
    }

    @Test func plannerRunsOnlyASingleMajor() {
        let m1 = makeItem(.npm, "m1", notify: .major), m2 = makeItem(.pnpm, "m2", notify: .major)
        let mac = makeItem(.macOS, "Tahoe", notify: .macOS), safe = makeItem(.npm, "ok")
        #expect(RunPlanner.plan([m1]) == [m1])
        #expect(RunPlanner.plan([m1, m2]).isEmpty)
        #expect(RunPlanner.plan([m1, safe]) == [safe])
        #expect(RunPlanner.plan([mac]).isEmpty)
        #expect(RunPlanner.updateAll([m1]).isEmpty)
    }

    @Test(arguments: [";rm -rf ~", "$(x)", "`id`", "a b", "", "-rf", "--cask", "x\n"])
    func hostileNamesRefused(name: String) {
        for source in [UpdateSource.homebrewFormula, .homebrewCask, .npm, .pnpm, .rustup, .uv] {
            #expect(throws: UpdateCommandError.self) { try UpdateCommandBuilder.command(for: makeItem(source, name)) }
        }
        #expect(throws: UpdateCommandError.self) { try UpdateCommandBuilder.command(for: makeItem(.appStore, name, password: true)) }
    }

    @Test func hostileVersionRefused() {
        #expect(throws: UpdateCommandError.self) { try UpdateCommandBuilder.command(for: makeItem(.npm, "ok", latest: "1.0;x")) }
        #expect(throws: UpdateCommandError.self) { try UpdateCommandBuilder.command(for: makeItem(.pnpm, "ok", latest: "$(id)")) }
        #expect(throws: UpdateCommandError.self) { try UpdateCommandBuilder.command(for: makeItem(.npm, "ok", latest: "")) }
    }

    @Test func adamIDMustBeDigits() {
        #expect(throws: UpdateCommandError.self) { try UpdateCommandBuilder.command(for: makeItem(.appStore, "12ab", password: true)) }
        #expect(throws: UpdateCommandError.self) { try UpdateCommandBuilder.command(for: makeItem(.appStore, "-5", password: true)) }
    }

    @Test func noShellAndNoGreedy() throws {
        for item in [makeItem(.homebrewFormula, "a"), makeItem(.homebrewCask, "b"), makeItem(.npm, "c")] {
            let c = try UpdateCommandBuilder.command(for: item)
            #expect(!["sh", "bash", "zsh", "/bin/sh"].contains(c.executable))
            #expect(!c.arguments.contains("--greedy"))
        }
    }
}

@Suite("Schedule")
struct ScheduleTests {
    private func cal(_ tz: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: tz)!
        return c
    }
    private func date(_ c: Calendar, _ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0) -> Date {
        c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }
    private let nine = DailyTime(hour: 9, minute: 0)

    @Test func sameDayWhenAhead() {
        let c = cal("Asia/Bangkok")
        let now = date(c, 2026, 11, 26, 7, 30)
        #expect(Schedule.nextRun(after: now, at: nine, calendar: c) == date(c, 2026, 11, 26, 9, 0))
    }

    @Test func nextDayWhenPassedOrExactlyNow() {
        let c = cal("Asia/Bangkok")
        #expect(Schedule.nextRun(after: date(c, 2026, 11, 26, 9, 0, 1), at: nine, calendar: c) == date(c, 2026, 11, 27, 9, 0))
        #expect(Schedule.nextRun(after: date(c, 2026, 11, 26, 9, 0), at: nine, calendar: c) == date(c, 2026, 11, 27, 9, 0))
        #expect(Schedule.nextRun(after: date(c, 2026, 12, 31, 23, 59), at: nine, calendar: c) == date(c, 2027, 1, 1, 9, 0))
    }

    @Test func dstSpringForwardKeepsWallClock() {
        let c = cal("America/New_York")  // 2026-03-08: 02:00 -> 03:00
        let now = date(c, 2026, 3, 7, 10, 0)
        let next = Schedule.nextRun(after: now, at: DailyTime(hour: 9, minute: 0), calendar: c)
        #expect(next == date(c, 2026, 3, 8, 9, 0))
        #expect(next.timeIntervalSince(now) == 22 * 3600)   // 23h day, so 22h to 09:00 next morning
        // A time inside the gap moves to the next valid time instead of vanishing.
        let gap = Schedule.nextRun(after: now, at: DailyTime(hour: 2, minute: 30), calendar: c)
        #expect(gap > now && gap <= date(c, 2026, 3, 8, 3, 30))
    }

    @Test func dstFallBackKeepsWallClock() {
        let c = cal("America/New_York")  // 2026-11-01: 02:00 -> 01:00
        let now = date(c, 2026, 10, 31, 10, 0)
        let next = Schedule.nextRun(after: now, at: nine, calendar: c)
        #expect(next == date(c, 2026, 11, 1, 9, 0))
        #expect(next.timeIntervalSince(now) == 24 * 3600)   // 25h day: 09:00 is 24h after 10:00 the day before
    }

    @Test func missedRunDetection() {
        let c = cal("Asia/Bangkok")
        let now = date(c, 2026, 11, 26, 10, 0)
        // Ran yesterday at 09:00, today's 09:00 passed: missed.
        #expect(Schedule.isRunMissed(lastRun: date(c, 2026, 11, 25, 9, 0), now: now, scheduled: nine, calendar: c))
        // Ran today at 09:00:05: not missed.
        #expect(!Schedule.isRunMissed(lastRun: date(c, 2026, 11, 26, 9, 0, 5), now: now, scheduled: nine, calendar: c))
        // Before today's time: yesterday's run is current.
        let early = date(c, 2026, 11, 26, 7, 0)
        #expect(!Schedule.isRunMissed(lastRun: date(c, 2026, 11, 25, 9, 5), now: early, scheduled: nine, calendar: c))
        #expect(Schedule.isRunMissed(lastRun: date(c, 2026, 11, 24, 9, 5), now: early, scheduled: nine, calendar: c))
        // Never ran.
        #expect(Schedule.isRunMissed(lastRun: nil, now: now, scheduled: nine, calendar: c))
        // Manual check at 09:30 counts as having run.
        #expect(!Schedule.isRunMissed(lastRun: date(c, 2026, 11, 26, 9, 30), now: now, scheduled: nine, calendar: c))
    }

    @Test func lastScheduledBoundary() {
        let c = cal("Asia/Bangkok")
        #expect(Schedule.lastScheduledRun(atOrBefore: date(c, 2026, 11, 26, 9, 0), at: nine, calendar: c) == date(c, 2026, 11, 26, 9, 0))
        #expect(Schedule.lastScheduledRun(atOrBefore: date(c, 2026, 11, 26, 8, 59), at: nine, calendar: c) == date(c, 2026, 11, 25, 9, 0))
    }

    @Test func clampsTime() {
        #expect(DailyTime(hour: 99, minute: -5) == DailyTime(hour: 23, minute: 0))
    }
}

@Suite("Process runner")
struct ProcessRunnerTests {
    private let env = BumpbarEnvironment.standard()

    @Test func capturesOutputAndExitCode() async {
        let r = await ProcessRunner().run(executable: "/bin/echo", arguments: ["hello", "$(x);y"], environment: env, timeout: 10)
        #expect(r.exitCode == 0 && !r.timedOut && !r.notFound)
        #expect(r.stdout == "hello $(x);y\n")   // argv, not a shell: nothing expanded
    }

    @Test func nonZeroExitAndStderr() async {
        let r = await ProcessRunner().run(executable: "/bin/ls", arguments: ["/definitely/not/here"], environment: env, timeout: 10)
        #expect(r.exitCode != 0 && !r.stderr.isEmpty)
    }

    @Test func timeoutTerminatesProcess() async {
        let start = Date()
        let r = await ProcessRunner(killGrace: 1).run(executable: "/bin/sleep", arguments: ["30"], environment: env, timeout: 0.5)
        #expect(r.timedOut)
        #expect(Date().timeIntervalSince(start) < 10)
        #expect(r.exitCode != 0)
    }

    @Test func missingExecutable() async {
        let r = await ProcessRunner().run(executable: "no-such-tool-xyz", arguments: [], environment: env, timeout: 5)
        #expect(r.notFound && r.exitCode == 127)
        let abs = await ProcessRunner().run(executable: "/no/such/tool", arguments: [], environment: env, timeout: 5)
        #expect(abs.notFound)
    }

    @Test func resolvesBareNameThroughFixedPath() async {
        let r = await ProcessRunner().run(executable: "echo", arguments: ["via-path"], environment: env, timeout: 5)
        #expect(r.stdout == "via-path\n")
    }

    @Test func childSeesOnlyTheFixedEnvironment() async {
        let r = await ProcessRunner().run(executable: "/usr/bin/env", arguments: [], environment: env, timeout: 5)
        let lines = Set(r.stdout.split(separator: "\n").map(String.init))
        #expect(lines.contains("HOMEBREW_NO_AUTO_UPDATE=1"))
        #expect(lines.contains("PATH=\(env["PATH"]!)"))
        #expect(!lines.contains { $0.hasPrefix("SSH_AUTH_SOCK=") })
    }

    @Test func largeOutputDoesNotDeadlock() async {
        let r = await ProcessRunner().run(executable: "/usr/bin/yes", arguments: ["bumpbar"], environment: env, timeout: 0.5)
        #expect(r.timedOut)
        #expect(r.stdout.count > 100_000)
    }

    @Test func environmentPath() {
        let p = BumpbarEnvironment.path(home: "/Users/test")
        #expect(p == "/opt/homebrew/bin:/opt/homebrew/sbin:/Users/test/.cargo/bin:/Users/test/.local/bin:/Users/test/Library/pnpm:/usr/bin:/bin:/usr/sbin:/sbin")
        #expect(BumpbarEnvironment.standard(home: "/Users/test", inherited: [:])["HOMEBREW_NO_AUTO_UPDATE"] == "1")
    }
}
