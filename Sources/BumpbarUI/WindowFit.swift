import SwiftUI
import AppKit

/// The MenuBarExtra window takes its size when it is created and grows with its content, but it never shrinks
/// again: a long list followed by the empty state (or a filter) left a window as tall as the old list with the
/// new content centred in it. Attached as a `.background` of the popover content, this keeps the hosting
/// window's height equal to the content height in both directions.
struct WindowFitter: NSViewRepresentable {
    func makeNSView(context: Context) -> FitView { FitView() }
    func updateNSView(_ view: FitView, context: Context) { view.scheduleFit() }

    /// Frame that is `contentHeight` tall (frame height, no title bar) and keeps the top edge and the origin x.
    static func fittedFrame(current: NSRect, contentHeight: CGFloat) -> NSRect {
        var frame = current
        frame.size.height = contentHeight
        frame.origin.y = current.maxY - contentHeight
        return frame
    }

    final class FitView: NSView {
        private var pending = false

        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); scheduleFit() }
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
            guard abs(window.frame.height - target) > 0.5 else { return }
            window.setFrame(WindowFitter.fittedFrame(current: window.frame, contentHeight: target), display: true)
        }
    }
}
