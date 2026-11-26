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
    static func hostedWindow(_ model: AppModel) async -> NSWindow {
        let host = NSHostingView(rootView: PopoverRoot(model: model))
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 400, y: 300), size: NSSize(width: 360, height: 700)),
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
