import Testing
import SwiftUI
@testable import BumpbarUI

/// Render each approved mockup frame from fixture state and compare measured rects with the mockup's spec.
/// Output (live.png, live-rects.json, diff.md, mockup.png) goes to `BUMPBAR_FIDELITY_OUT/menu-<frame>/`.
@MainActor
@Suite(.serialized)
struct FidelityTests {
    /// Divergences accepted as unavoidable, per frame: key -> reason. Never widen the tolerance instead.
    static let known: [String: [String: String]] = [:]

    func check(_ frame: String, _ r: FrameResult) {
        let allowed = Set((Self.known[frame] ?? [:]).keys)
        let unexpected = r.failedKeys.subtracting(allowed)
        #expect(unexpected.isEmpty, "menu-\(frame): failing keys \(unexpected.sorted())")
        print("FIDELITY menu-\(frame) keys \(r.keysPassed) PASS / \(r.failedKeys.count) FAIL of \(r.totalKeys)")
    }

    @Test func populated() throws {
        let r = try Fidelity.run(frame: "populated", view: PopoverView(state: Fixtures.populated()), width: 360, known: Self.known["populated"] ?? [:])
        check("populated", r)
    }
    @Test func dark() throws {
        let r = try Fidelity.run(frame: "dark", view: PopoverView(state: Fixtures.dark()), width: 360, dark: true, known: Self.known["dark"] ?? [:])
        check("dark", r)
    }
    @Test func updating() throws {
        let r = try Fidelity.run(frame: "updating", view: PopoverView(state: Fixtures.updating()), width: 360, known: Self.known["updating"] ?? [:])
        check("updating", r)
    }
    @Test func empty() throws {
        let r = try Fidelity.run(frame: "empty", view: PopoverView(state: Fixtures.empty()), width: 360, known: Self.known["empty"] ?? [:])
        check("empty", r)
    }
    @Test func selfupdate() throws {
        let r = try Fidelity.run(frame: "selfupdate", view: PopoverView(state: Fixtures.selfUpdate()), width: 360, known: Self.known["selfupdate"] ?? [:])
        check("selfupdate", r)
    }
    @Test func settings() throws {
        let view = MockWindowChrome(title: "Bumpbar Settings") { SettingsView(model: Fixtures.settingsModel()) }.frame(width: 460)
        let r = try Fidelity.run(frame: "settings", view: view, width: 460, known: Self.known["settings"] ?? [:])
        check("settings", r)
    }
    @Test func log() throws {
        let view = MockWindowChrome(title: "playwright: update failed", titleKeys: ["log-title"]) { LogView(content: Fixtures.logContent()) }.frame(width: 640)
        let r = try Fidelity.run(frame: "log", view: view, width: 640, known: Self.known["log"] ?? [:])
        check("log", r)
    }
    @Test func icons() throws {
        let r = try Fidelity.run(frame: "icons", view: MenuBarIconGallery(), width: nil, known: Self.known["icons"] ?? [:])
        check("icons", r)
    }
    @Test func password() throws {
        let r = try Fidelity.run(frame: "password", view: PasswordPromptView(model: Fixtures.password()), width: 300, known: Self.known["password"] ?? [:])
        check("password", r)
    }
    @Test func passwordDark() throws {
        let r = try Fidelity.run(frame: "password-dark", view: PasswordPromptView(model: Fixtures.passwordDark()), width: 300, dark: true, known: Self.known["password-dark"] ?? [:])
        check("password-dark", r)
    }
    @Test func passwordDarkWrong() throws {
        let r = try Fidelity.run(frame: "password-dark-wrong", view: PasswordPromptView(model: Fixtures.passwordDark(wrong: true)), width: 300, dark: true,
                                 known: Self.known["password-dark-wrong"] ?? [:])
        check("password-dark-wrong", r)
    }
    @Test func retryRunning() throws {
        let logs = QAFixtures.retryLogs()
        let view = MockWindowChrome(title: logs.running.title, titleKeys: ["log-title"]) { LogView(content: logs.running, retry: .running) }.frame(width: 640)
        check("retry-running", try Fidelity.run(frame: "retry-running", view: view, width: 640, known: Self.known["retry-running"] ?? [:]))
    }
    @Test func retryDone() throws {
        let logs = QAFixtures.retryLogs()
        let view = MockWindowChrome(title: logs.done.title, titleKeys: ["log-title"]) { LogView(content: logs.done, retry: .hidden(previous: "Warning (timed out)")) }.frame(width: 640)
        check("retry-done", try Fidelity.run(frame: "retry-done", view: view, width: 640, known: Self.known["retry-done"] ?? [:]))
    }
    @Test func retryBlocked() throws {
        let logs = QAFixtures.retryLogs()
        let view = MockWindowChrome(title: logs.before.title, titleKeys: ["log-title"]) { LogView(content: logs.before, retry: .blocked) }.frame(width: 640)
        check("retry-blocked", try Fidelity.run(frame: "retry-blocked", view: view, width: 640, known: Self.known["retry-blocked"] ?? [:]))
    }
    @Test func many() throws {
        let r = try Fidelity.run(frame: "many", view: PopoverView(state: Fixtures.many()), width: 360, known: Self.known["many"] ?? [:])
        check("many", r)
        // Badge strip under frame 9 (37 and 99+): rendered for the side-by-side set, not part of the spec keys.
        let (png, _) = try Fidelity.render(MenuBarBadgeDemo(), width: nil)
        try png.write(to: Fidelity.outputRoot.appendingPathComponent("menu-many/badges-live.png"))
    }
    @Test func majorCollapsed() throws {
        check("major-collapsed", try Fidelity.run(frame: "major-collapsed", view: PopoverView(state: Fixtures.majorCollapsed()), width: 360, dark: true, known: Self.known["major-collapsed"] ?? [:]))
    }
    @Test func majorExpanded() throws {
        check("major-expanded", try Fidelity.run(frame: "major-expanded", view: PopoverView(state: Fixtures.majorExpanded()), width: 360, dark: true, known: Self.known["major-expanded"] ?? [:]))
    }
    @Test func checkingFast() throws {
        check("checking-fast", try Fidelity.run(frame: "checking-fast", view: PopoverView(state: Fixtures.checking(slow: false)), width: 360, dark: true, known: Self.known["checking-fast"] ?? [:]))
    }
    @Test func checkingSlow() throws {
        check("checking-slow", try Fidelity.run(frame: "checking-slow", view: PopoverView(state: Fixtures.checking(slow: true)), width: 360, dark: true, known: Self.known["checking-slow"] ?? [:]))
    }
    @Test func copiedRow() throws {
        let view = GroupView(group: Fixtures.copiedGroup(), isLast: true, actions: .none, firstCollapsedID: nil, firstExpandedID: nil)
        check("copied-row", try Fidelity.run(frame: "copied-row", view: view, width: 360, dark: true, known: Self.known["copied-row"] ?? [:]))
    }
}
