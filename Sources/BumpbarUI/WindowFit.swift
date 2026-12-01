import SwiftUI
import AppKit

/// The MenuBarExtra window takes its size when it is created and grows with its content, but it never shrinks
/// again: a long list followed by the empty state (or a filter) left a window as tall as the old list with the
/// new content centred in it. Attached as a `.background` of the popover content, this keeps the hosting
/// window's height equal to the content height in both directions.
///
/// With `statusItemWindow` set (the popover only), it also keeps the window anchored under the menu bar icon: macOS
/// places the popover under the status item when it opens, but the status item changes width with its state (spinner
/// vs badge with a count) and moves left or right while the popover stays open, and the popover kept its old x.
struct WindowFitter: NSViewRepresentable {
    /// Called every time the hosting window becomes the key window, i.e. on every open of the popover (the SwiftUI
    /// `onAppear` of a MenuBarExtra window fires only for the first open).
    var onShow: (@MainActor () -> Void)?
    /// Finds the window of the app's status item (the menu bar icon); nil = no anchoring (settings, log, password panel).
    var statusItemWindow: (@MainActor () -> NSWindow?)?
    /// Called when the hosting window stops being the key window, i.e. the popover closed (open security details do not
    /// stay open for the next time).
    var onHide: (@MainActor () -> Void)?

    func makeNSView(context: Context) -> FitView {
        let v = FitView(); v.onShow = onShow; v.onHide = onHide; v.statusItemWindow = statusItemWindow; return v
    }
    func updateNSView(_ view: FitView, context: Context) {
        view.onShow = onShow; view.onHide = onHide; view.statusItemWindow = statusItemWindow; view.scheduleFit()
    }

    /// Frame that is `contentHeight` tall (frame height, no title bar) and keeps the top edge and the origin x.
    static func fittedFrame(current: NSRect, contentHeight: CGFloat) -> NSRect {
        var frame = current
        frame.size.height = contentHeight
        frame.origin.y = current.maxY - contentHeight
        return frame
    }

    /// Frame whose left edge keeps `offset` from the status item's left edge (the relation macOS gave the popover when
    /// it opened), clamped into `screen` (the visible frame) like macOS does near the right edge. Size and y unchanged.
    static func anchoredFrame(window: NSRect, statusItem: NSRect, offset: CGFloat, screen: NSRect?) -> NSRect {
        var frame = window
        frame.origin.x = statusItem.minX + offset
        if let screen {
            frame.origin.x = max(screen.minX, min(frame.origin.x, screen.maxX - frame.width))
        }
        return frame
    }

    final class FitView: NSView {
        private var pending = false
        var onShow: (@MainActor () -> Void)?
        var onHide: (@MainActor () -> Void)?
        var statusItemWindow: (@MainActor () -> NSWindow?)?
        nonisolated(unsafe) private var keyObserver: NSObjectProtocol?
        nonisolated(unsafe) private var resignObserver: NSObjectProtocol?
        nonisolated(unsafe) private var anchorObservers: [NSObjectProtocol] = []
        private weak var observedStatusWindow: NSWindow?
        /// popover x - status item x, taken from the frame macOS gave the popover when it opened.
        private var anchorOffset: CGFloat?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver); self.keyObserver = nil }
            if let resignObserver { NotificationCenter.default.removeObserver(resignObserver); self.resignObserver = nil }
            anchorOffset = nil
            if let window {
                resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.onHide?() }
                }
                keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        // Every open: macOS has just placed the window under the status item; take that relation.
                        self?.captureAnchor()
                        self?.onShow?()
                    }
                }
            }
            scheduleFit()
        }

        deinit {
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
            if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
            for o in anchorObservers { NotificationCenter.default.removeObserver(o) }
        }
        override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); scheduleFit() }

        func scheduleFit() {
            guard !pending else { return }
            pending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.pending = false
                self.fit()
            }
        }

        private func fit() {
            guard let window, bounds.height > 1 else { return }
            let target = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height)).height
            var frame = window.frame
            if abs(frame.height - target) > 0.5 { frame = WindowFitter.fittedFrame(current: frame, contentHeight: target) }
            frame = anchored(frame)
            guard frame != window.frame else { return }
            window.setFrame(frame, display: true)
        }

        // MARK: Status item anchoring (popover only)

        /// Locates the status item window, observes its moves and resizes, and records the current x relation.
        private func captureAnchor() {
            guard let window, window.isVisible, let status = locateStatusWindow() else { return }
            anchorOffset = window.frame.minX - status.frame.minX
        }

        private func locateStatusWindow() -> NSWindow? {
            guard let statusItemWindow, let status = statusItemWindow(), status !== window else { return nil }
            if status !== observedStatusWindow {
                for o in anchorObservers { NotificationCenter.default.removeObserver(o) }
                anchorObservers = [NSWindow.didMoveNotification, NSWindow.didResizeNotification].map { name in
                    NotificationCenter.default.addObserver(forName: name, object: status, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.reanchor() }
                    }
                }
                observedStatusWindow = status
            }
            return status
        }

        /// The status item moved or changed width: move the open popover with it.
        private func reanchor() {
            guard let window else { return }
            let frame = anchored(window.frame)
            if frame != window.frame { window.setFrame(frame, display: true) }
        }

        /// `frame` moved so it keeps the recorded relation to the status item; unchanged without anchoring, while the
        /// popover is closed (macOS places it again on the next open) or before the relation is known.
        private func anchored(_ frame: NSRect) -> NSRect {
            guard statusItemWindow != nil, let window else { return frame }
            guard window.isVisible else { anchorOffset = nil; return frame }
            guard let status = locateStatusWindow() else { return frame }
            if anchorOffset == nil { anchorOffset = window.frame.minX - status.frame.minX }
            guard let offset = anchorOffset else { return frame }
            let screen = (window.screen ?? status.screen ?? NSScreen.main)?.visibleFrame
            return WindowFitter.anchoredFrame(window: frame, statusItem: status.frame, offset: offset, screen: screen)
        }
    }
}
