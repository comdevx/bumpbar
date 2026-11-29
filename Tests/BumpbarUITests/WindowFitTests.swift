import Testing
import SwiftUI
import AppKit
import BumpbarCore
@testable import BumpbarUI

/// Regression (sweep after task 7): the MenuBarExtra window grew with its content but never shrank again (long
/// list -> empty state stayed 704 pt tall, even after reopening), leaving a centred, half-empty window. The window
/// frame must follow the content height in both directions.
@MainActor
struct WindowFitTests {
    static func settle() { for _ in 0..<8 { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) } }

    /// Runs the main run loop until `condition` holds (or 5 s pass); window resizing happens on later loop turns.
    /// No display cycle runs in a test process, so layout is forced on every turn. 5 s, not 2 s: under a full
    /// parallel `swift test` the panel shrink once missed a 2 s budget (flake 2026-11-27); a window that never
    /// shrinks still fails, it just fails after 5 s.
    static func settle(_ window: NSWindow, until condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline {
            window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// A borderless window hosting the popover like the MenuBarExtra window does: it takes its size once and does
    /// not follow the hosted view by itself (`sizingOptions = []`; the app's real window showed exactly this).
    static func hostedWindow(_ model: AppModel, origin: NSPoint = NSPoint(x: 400, y: 300),
                             statusItemWindow: (@MainActor () -> NSWindow?)? = nil) async -> NSWindow {
        let root = statusItemWindow.map { PopoverRoot(model: model, statusItemWindow: $0) } ?? PopoverRoot(model: model)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(origin: origin, size: NSSize(width: 360, height: 700)),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.alphaValue = 0; window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        await settle(window, until: { false })
        return window
    }

    @Test func windowShrinksWhenTheListBecomesEmpty() async {
        let model = Fixtures.model(results: PopoverHeightTests.longResults)
        let window = await Self.hostedWindow(model)
        defer { window.orderOut(nil) }
        let tall = window.frame.height
        #expect(tall > 400, "fixture window should be tall (\(tall))")
        model.setResults([], checkedAt: Fixtures.date(9, 0))
        await Self.settle(window, until: { window.frame.height < 400 })
        let short = window.frame.height
        let natural = PopoverHeightTests.naturalHeight(Fixtures.empty())
        #expect(abs(short - natural) < 2, "window \(short) vs empty content \(natural) (was \(tall))")
    }

    @Test func windowKeepsItsTopEdgeWhenResizing() async {
        let model = Fixtures.model(results: PopoverHeightTests.longResults)
        let window = await Self.hostedWindow(model)
        defer { window.orderOut(nil) }
        let top = window.frame.maxY
        model.setResults([], checkedAt: Fixtures.date(9, 0))
        await Self.settle(window, until: { window.frame.height < 400 })
        #expect(window.frame.height < 400, "window should have shrunk (\(window.frame.height))")
        #expect(abs(window.frame.maxY - top) < 0.5, "top moved from \(top) to \(window.frame.maxY)")
        model.setResults(PopoverHeightTests.longResults, checkedAt: Fixtures.date(9, 0))
        await Self.settle(window, until: { window.frame.height > 400 })
        #expect(window.frame.height > 400, "window should have grown again (\(window.frame.height))")
        #expect(abs(window.frame.maxY - top) < 0.5)
    }
}

/// The password panel must follow its content in both directions (the "Wrong password" line appears and
/// disappears): it grew by luck of the hosting view's minimum size, but never shrank back (real app: 313 -> 312
/// instead of 296).
@MainActor
struct PasswordPanelFitTests {
    @Test func panelGrowsAndShrinksWithTheWrongPasswordLine() async {
        let model = PasswordPromptModel(itemName: "ZeroTier One", userName: "jane")
        let panel = PanelPromptPresenter.makePanel(for: model)
        panel.alphaValue = 0; panel.ignoresMouseEvents = true
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil }
        await WindowFitTests.settle(panel, until: { false })
        let plain = panel.frame.height
        let top = panel.frame.maxY

        model.wrongPassword = true
        await WindowFitTests.settle(panel, until: { panel.frame.height > plain + 10 })
        let wrong = panel.frame.height
        #expect(wrong > plain + 10, "panel should grow for the wrong-password line (\(plain) -> \(wrong))")
        #expect(abs(panel.frame.maxY - top) < 0.5, "top edge moved")

        model.wrongPassword = false
        await WindowFitTests.settle(panel, until: { abs(panel.frame.height - plain) < 1 })
        #expect(abs(panel.frame.height - plain) < 1, "panel should shrink back to \(plain), is \(panel.frame.height) (was \(wrong))")
    }
}

/// Bug 2026-11-29: macOS places the popover under the status item when it opens, but the status item changes width
/// with its state (spinner 37 pt -> badge with a count 54 pt after a run) and its left edge moves while the popover
/// stays open; the popover kept its old x (real app: item 966 -> 948, window stayed at 967). The popover must keep
/// the x relation it had at open and stay on screen.
@MainActor
struct PopoverAnchorTests {
    /// Stands in for the app's `NSStatusBarWindow`: moving it posts the same move/resize notifications.
    static func fakeStatusItemWindow(x: CGFloat, y: CGFloat, width: CGFloat = 37) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: x, y: y, width: width, height: 24), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.alphaValue = 0; w.ignoresMouseEvents = true
        w.orderFrontRegardless()
        return w
    }

    @Test func popoverFollowsTheStatusItemWhenItChangesWidth() async {
        let status = Self.fakeStatusItemWindow(x: 399, y: 1100)
        defer { status.orderOut(nil) }
        let window = await WindowFitTests.hostedWindow(Fixtures.model(results: PopoverHeightTests.longResults),
                                                        statusItemWindow: { status })
        defer { window.orderOut(nil) }
        let opened = window.frame
        #expect(abs(opened.minX - 400) < 0.5, "popover should open where it was placed (\(opened.minX))")

        // Spinner -> badge: the item grows 17 pt to the left (966,37 -> 948,54 in the real app).
        status.setFrame(NSRect(x: 381, y: 1100, width: 54, height: 24), display: false)
        await WindowFitTests.settle(window, until: { abs(window.frame.minX - 382) < 0.5 })
        #expect(abs(window.frame.minX - 382) < 0.5, "popover x \(window.frame.minX) should follow the item to 382")
        #expect(abs(window.frame.maxY - opened.maxY) < 0.5, "top edge moved")
        #expect(abs(window.frame.width - opened.width) < 0.5 && abs(window.frame.height - opened.height) < 0.5, "size changed")

        // Badge -> spinner: back to the right.
        status.setFrame(NSRect(x: 405, y: 1100, width: 37, height: 24), display: false)
        await WindowFitTests.settle(window, until: { abs(window.frame.minX - 406) < 0.5 })
        #expect(abs(window.frame.minX - 406) < 0.5, "popover x \(window.frame.minX) should follow the item to 406")
    }

    @Test func popoverWithoutStatusItemKeepsItsX() async {
        // Settings, log and password windows attach WindowFitter without a status item: x never changes.
        let window = await WindowFitTests.hostedWindow(Fixtures.model(results: PopoverHeightTests.longResults),
                                                        statusItemWindow: { nil })
        defer { window.orderOut(nil) }
        #expect(abs(window.frame.minX - 400) < 0.5)
    }

    // MARK: geometry

    let screen = NSRect(x: 0, y: 0, width: 1512, height: 944)
    let popover = NSRect(x: 967, y: 300, width: 360, height: 640)

    @Test func followsTheItemByTheSameDelta() {
        let left = WindowFitter.anchoredFrame(window: popover, statusItem: NSRect(x: 948, y: 944, width: 54, height: 24), offset: 1, screen: screen)
        #expect(left.minX == 949)
        let right = WindowFitter.anchoredFrame(window: popover, statusItem: NSRect(x: 1000, y: 944, width: 37, height: 24), offset: 1, screen: screen)
        #expect(right.minX == 1001)
        for f in [left, right] {
            #expect(f.size == popover.size && f.minY == popover.minY && f.maxY == popover.maxY)
        }
    }

    @Test func clampedAtTheRightScreenEdge() {
        let f = WindowFitter.anchoredFrame(window: popover, statusItem: NSRect(x: 1400, y: 944, width: 54, height: 24), offset: 1, screen: screen)
        #expect(f.maxX == screen.maxX, "\(f)")
        #expect(f.size == popover.size && f.minY == popover.minY)
    }

    @Test func clampedAtTheLeftScreenEdge() {
        let f = WindowFitter.anchoredFrame(window: popover, statusItem: NSRect(x: -40, y: 944, width: 37, height: 24), offset: 1, screen: screen)
        #expect(f.minX == screen.minX)
    }

    @Test func keepsANegativeOffsetMacOSGaveNearTheEdge() {
        // Opened clamped (window left of the item); moving 18 pt left keeps the same relation.
        let f = WindowFitter.anchoredFrame(window: popover, statusItem: NSRect(x: 1382, y: 944, width: 54, height: 24), offset: -230, screen: screen)
        #expect(f.minX == 1152)
    }

    @Test func noScreenMeansNoClamp() {
        let f = WindowFitter.anchoredFrame(window: popover, statusItem: NSRect(x: 5000, y: 944, width: 37, height: 24), offset: 1, screen: nil)
        #expect(f.minX == 5001)
    }
}
