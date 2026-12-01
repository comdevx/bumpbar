import SwiftUI
import AppKit

/// Long-name scrolling (decision 2026-12-01, mockup `docs/mockups/marquee.html`). Pure plan and rules first (unit tested),
/// then the view that applies them to a row name.

/// Visual state of the scrolling name at one instant.
struct MarqueeFrame: Equatable {
    /// Horizontal shift of the text, 0 or negative.
    var offset: CGFloat
    /// Width of the fade on the left and right edge.
    var fadeLeft: CGFloat
    var fadeRight: CGFloat
}

/// How one overflowing name moves.
struct MarqueePlan: Equatable {
    enum Kind: Equatable { case once, loop }

    static let speed: CGFloat = 30            // pt per second
    static let startDelay = 0.6               // s after entering before the first frame of motion
    static let minGlide = 1.2                 // s, small overflow
    static let hold = 1.5                     // s, small overflow, at the far end
    static let extra: CGFloat = 8             // pt past the last glyph, small overflow
    static let gap: CGFloat = 24              // pt between the two copies, long overflow
    static let fade: CGFloat = 16             // pt, mask on both edges while scrolling
    static let smallLimit: CGFloat = 40       // pt: below this the name plays once
    static let loopRest = 0.6                 // s between two loops
    static let maxLoops = 2
    static let leaveFade = 0.15               // s, fade back to rest
    static let fitTolerance: CGFloat = 0.5

    let kind: Kind
    let textWidth: CGFloat
    let viewWidth: CGFloat

    /// nil when the name fits (it never moves).
    init?(textWidth: CGFloat, viewWidth: CGFloat) {
        guard viewWidth > 0, textWidth - viewWidth > Self.fitTolerance else { return nil }
        self.textWidth = textWidth; self.viewWidth = viewWidth
        kind = textWidth - viewWidth < Self.smallLimit ? .once : .loop
    }

    var overflow: CGFloat { textWidth - viewWidth }
    /// Small overflow: how far the text glides (overflow + 8 pt).
    var shift: CGFloat { overflow + Self.extra }
    /// Small overflow: duration of one glide (at least 1.2 s).
    var glide: Double { max(Self.minGlide, Double(shift / Self.speed)) }
    /// Long overflow: distance of one loop (text + 24 pt gap) and its duration at 30 pt/s.
    var loopDistance: CGFloat { textWidth + Self.gap }
    var loopDuration: Double { Double(loopDistance / Self.speed) }
    var loops: Int { kind == .loop ? Self.maxLoops : 1 }

    var totalDuration: Double {
        switch kind {
        case .once: 2 * glide + Self.hold
        case .loop: Double(Self.maxLoops) * (loopDuration + Self.loopRest)
        }
    }

    private static func ease(_ t: Double) -> CGFloat { CGFloat(t * t * (3 - 2 * t)) }   // ease-in-out

    /// Reference curve of the motion `t` seconds after the first frame (clamped to the end). The view animates the same
    /// timing with SwiftUI animations (offset only); this is the specification the unit tests pin down.
    func frame(at time: Double) -> MarqueeFrame {
        let t = min(max(time, 0), totalDuration)
        switch kind {
        case .once:
            let g = glide, f = Self.fade
            if t < g { let p = Self.ease(t / g); return MarqueeFrame(offset: -shift * p, fadeLeft: f * p, fadeRight: f * (1 - p)) }
            if t < g + Self.hold { return MarqueeFrame(offset: -shift, fadeLeft: f, fadeRight: 0) }
            let p = Self.ease(min(1, (t - g - Self.hold) / g))
            return MarqueeFrame(offset: -shift * (1 - p), fadeLeft: f * (1 - p), fadeRight: f * p)
        case .loop:
            let cycle = loopDuration + Self.loopRest
            let c = min(t, totalDuration - 0.000001).truncatingRemainder(dividingBy: cycle)
            let x = min(c, loopDuration)
            let e = 0.3, f = Self.fade
            let left: CGFloat = x < e ? f * CGFloat(x / e) : (x > loopDuration - e ? f * CGFloat(max(0, (loopDuration - x) / e)) : f)
            let dist = t >= totalDuration ? loopDistance : loopDistance * CGFloat(x / loopDuration)
            return MarqueeFrame(offset: -dist, fadeLeft: left, fadeRight: f)
        }
    }
}

/// Which rows may scroll, and what Reduce Motion shows instead.
enum MarqueeRules {
    /// The pointer over the row's text column (or keyboard focus on the row) triggers; Copy, Update and Software Update never do.
    static func shouldScroll(plan: MarqueePlan?, hoveringTextColumn: Bool, focused: Bool, detailsOpen: Bool, reduceMotion: Bool) -> Bool {
        plan != nil && (hoveringTextColumn || focused) && !detailsOpen && !reduceMotion
    }

    /// Reduce Motion: the full name as a help tag, and only for a truncated name.
    static func helpTag(name: String, plan: MarqueePlan?, reduceMotion: Bool) -> String? {
        reduceMotion && plan != nil ? name : nil
    }
}

/// Test hook: behaves as if the pointer were over every text column.
private struct MarqueeForceHoverKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var marqueeForceHover: Bool {
        get { self[MarqueeForceHoverKey.self] }
        set { self[MarqueeForceHoverKey.self] = newValue }
    }
}

/// Test hook: pretends the pointer or keyboard focus is on a row's text column, or the pointer is over the row's
/// trailing control (row hover only). Feeds the row's own state, so the call site into `MarqueeName` stays under test.
struct RowInteractionForce: Equatable {
    var columnHover = false
    var columnFocus = false
    var rowHover = false
}
private struct RowInteractionForceKey: EnvironmentKey { static let defaultValue = RowInteractionForce() }
extension EnvironmentValues {
    var rowInteractionForce: RowInteractionForce {
        get { self[RowInteractionForceKey.self] }
        set { self[RowInteractionForceKey.self] = newValue }
    }
}

/// Folds one set of measured widths into the stored ones: every change re-measures (a trailing control that changes
/// width, e.g. Update replaced by a run status, changes the name's width), jitter below 0.01 pt is ignored.
enum MarqueeMeasure {
    static func apply(_ measured: [String: CGFloat], viewWidth: CGFloat, textWidth: CGFloat) -> (viewWidth: CGFloat, textWidth: CGFloat) {
        var v = viewWidth, t = textWidth
        if let w = measured["view"], abs(w - v) > 0.01 { v = w }
        if let w = measured["text"], abs(w - t) > 0.01 { t = w }
        return (v, t)
    }
}

private struct MarqueeWidthKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) { value.merge(nextValue()) { $1 } }
}

/// The moving copy of a name, drawn and animated by Core Animation: the render server runs the animation, so the app does
/// no per-frame work (a SwiftUI-animated offset re-rendered the whole popover display list every frame, ~27 % CPU).
/// Fixed 16 pt fade mask on both edges, one linear or eased keyframe animation, nothing else.
struct MarqueeLayerText: NSViewRepresentable {
    let text: String
    let color: Color
    let plan: MarqueePlan

    func makeNSView(context: Context) -> MarqueeLayerView { MarqueeLayerView() }
    func updateNSView(_ v: MarqueeLayerView, context: Context) {
        v.configure(text: text, color: NSColor(color), plan: plan)
    }
}

final class MarqueeLayerView: NSView {
    private let content = CALayer()
    private let mask = CAGradientLayer()
    private var signature = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(content)
        mask.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        mask.startPoint = CGPoint(x: 0, y: 0.5); mask.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.mask = mask
        setAccessibilityElement(false)       // the base Text carries the full name once
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// True while the render server runs the scroll animation (tests read it; nothing else does).
    var isAnimating: Bool { content.animation(forKey: "marquee") != nil }
    /// The running animation (tests compare it with the plan).
    var runningAnimation: CAAnimation? { content.animation(forKey: "marquee") }

    func configure(text: String, color: NSColor, plan: MarqueePlan) {
        let sig = "\(text)|\(color)|\(plan.textWidth)|\(plan.viewWidth)"
        guard sig != signature else { return }
        signature = sig
        content.sublayers = nil; content.removeAllAnimations()
        let font = NSFont.systemFont(ofSize: 13)
        let lh = ceil(NSLayoutManager().defaultLineHeight(for: font))
        let w = ceil(plan.textWidth)
        let copies = plan.kind == .loop ? 2 : 1
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        for i in 0..<copies {
            let t = CATextLayer()
            t.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
            t.contentsScale = scale
            t.truncationMode = .none; t.isWrapped = false
            t.frame = CGRect(x: CGFloat(i) * (w + MarqueePlan.gap), y: 0, width: w + 2, height: lh)
            content.addSublayer(t)
        }
        needsLayout = true
        layoutSubviews()
        content.add(Self.animation(for: plan), forKey: "marquee")
    }

    override func layout() { super.layout(); layoutSubviews() }

    private func layoutSubviews() {
        let b = bounds
        let lh = ceil(NSLayoutManager().defaultLineHeight(for: NSFont.systemFont(ofSize: 13)))
        content.frame = CGRect(x: 0, y: (b.height - lh) / 2, width: b.width, height: lh)
        mask.frame = b
        let f = b.width > 0 ? min(0.5, MarqueePlan.fade / b.width) : 0
        mask.locations = [0, NSNumber(value: Double(f)), NSNumber(value: Double(1 - f)), 1]
    }

    /// Small overflow: eased glide, hold, eased glide back. Long overflow: linear 30 pt/s loop (text + 24 pt gap), a rest of
    /// 0.6 s, repeated twice. Both are keyframes of one animation on the render server.
    static func animation(for plan: MarqueePlan) -> CAAnimation {
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.isRemovedOnCompletion = false; a.fillMode = .forwards
        switch plan.kind {
        case .once:
            let tt = plan.totalDuration, g = plan.glide
            a.values = [0, -plan.shift, -plan.shift, 0]
            a.keyTimes = [0, NSNumber(value: g / tt), NSNumber(value: (g + MarqueePlan.hold) / tt), 1]
            a.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .easeInEaseOut)]
            a.duration = tt
        case .loop:
            let cycle = plan.loopDuration + MarqueePlan.loopRest
            a.values = [0, -plan.loopDistance, -plan.loopDistance]
            a.keyTimes = [0, NSNumber(value: plan.loopDuration / cycle), 1]
            a.calculationMode = .linear
            a.duration = cycle; a.repeatCount = Float(MarqueePlan.maxLoops)
        }
        return a
    }
}

/// Captures the window that hosts a view (only that window's key changes may stop a marquee).
private struct WindowReader: NSViewRepresentable {
    let onChange: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) { DispatchQueue.main.async { [weak v] in onChange(v?.window) } }
}

/// The name of a row. At rest it is a one-line truncated `Text` (tail ellipsis) and nothing runs. The moving copy lives in an
/// overlay clipped to the truncated frame, and the full-width measurement in a background, so neither reports an ideal width.
/// The measurement lives in `base` and only re-emits when the text or the width changes; motion is a Core Animation keyframe
/// animation, so no timer or per-frame work exists in the app.
struct MarqueeName: View {
    let text: String
    let color: Color
    let hovering: Bool
    let focused: Bool
    let detailsOpen: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.marqueeForceHover) private var forceHover
    @State private var viewWidth: CGFloat = 0
    @State private var textWidth: CGFloat = 0
    @State private var phase: Phase = .idle
    @State private var windowClosed = false
    @State private var hostWindow: WeakWindow?
    @State private var scrollOpacity: Double = 1
    @State private var baseOpacity: Double = 1

    final class WeakWindow { weak var window: NSWindow?; init(_ w: NSWindow?) { window = w } }

    enum Phase: Equatable { case idle, running(MarqueePlan), leaving, rested }

    private var plan: MarqueePlan? { MarqueePlan(textWidth: textWidth, viewWidth: viewWidth) }
    private var eligible: Bool {
        !windowClosed && MarqueeRules.shouldScroll(plan: plan, hoveringTextColumn: hovering || forceHover, focused: focused,
                                                   detailsOpen: detailsOpen, reduceMotion: reduceMotion)
    }
    private struct DriveKey: Equatable { var eligible: Bool; var plan: MarqueePlan? }

    private var font: Font { .ui(13) }

    private var base: some View {
        Text(text).font(font).foregroundStyle(color).lineLimit(1).truncationMode(.tail)
            .opacity(baseOpacity)
            .background(GeometryReader { g in Color.clear.preference(key: MarqueeWidthKey.self, value: ["view": g.size.width]) })
            .background(alignment: .leading) {
                Text(text).font(font).lineLimit(1).fixedSize().hidden().accessibilityHidden(true)
                    .background(GeometryReader { g in Color.clear.preference(key: MarqueeWidthKey.self, value: ["text": g.size.width]) })
            }
            .onPreferenceChange(MarqueeWidthKey.self) { v in
                let n = MarqueeMeasure.apply(v, viewWidth: viewWidth, textWidth: textWidth)
                if n.viewWidth != viewWidth { viewWidth = n.viewWidth }
                if n.textWidth != textWidth { textWidth = n.textWidth }
            }
    }

    var body: some View {
        base
            .overlay(alignment: .leading) {
                switch phase {
                case .running(let p): MarqueeLayerText(text: text, color: color, plan: p).opacity(scrollOpacity)
                case .leaving: if let p = plan { MarqueeLayerText(text: text, color: color, plan: p).opacity(scrollOpacity) }
                case .idle, .rested: EmptyView()
                }
            }
            .help(MarqueeRules.helpTag(name: text, plan: plan, reduceMotion: reduceMotion) ?? "")
            .task(id: DriveKey(eligible: eligible, plan: plan)) { await drive() }
            .background(WindowReader { w in if hostWindow?.window !== w { hostWindow = WeakWindow(w) } })
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { n in
                // Only this popover's window closing stops the marquee (not another window or a test window).
                if let w = hostWindow?.window, n.object as? NSWindow === w { windowClosed = true; reset() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { n in
                if let w = hostWindow?.window, n.object as? NSWindow === w { windowClosed = false }
            }
            .onDisappear { reset() }
    }

    private func reset() {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { phase = .idle; scrollOpacity = 1; baseOpacity = 1 }
    }

    @MainActor private func drive() async {
        if eligible, let plan {
            do {
                try await Task.sleep(for: .seconds(MarqueePlan.startDelay))
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { scrollOpacity = 1; baseOpacity = 0; phase = .running(plan) }
                try await Task.sleep(for: .seconds(plan.totalDuration))
                reset(); phase = .rested
            } catch { }
            return
        }
        switch phase {
        case .running, .leaving:
            // Fade back to rest over 0.15 s (opacity only, no snap): the moving copy out, then the ellipsis text in.
            phase = .leaving
            let half = MarqueePlan.leaveFade / 2
            withAnimation(.linear(duration: half)) { scrollOpacity = 0 }
            try? await Task.sleep(for: .seconds(half))
            if Task.isCancelled { return }
            withAnimation(.linear(duration: half)) { baseOpacity = 1 }
            try? await Task.sleep(for: .seconds(half))
            if !Task.isCancelled { reset() }
        case .rested: phase = .idle
        case .idle: break
        }
    }
}
