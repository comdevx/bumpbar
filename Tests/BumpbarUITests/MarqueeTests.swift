import Testing
import SwiftUI
import AppKit
import BumpbarCore
@testable import BumpbarUI

/// Long-name scrolling (decision 2026-12-01): plan, durations, trigger rules, and the hosted window.
@MainActor
struct MarqueeTests {
    // MARK: Classification and durations

    @Test func nameThatFitsHasNoPlan() {
        #expect(MarqueePlan(textWidth: 100, viewWidth: 100) == nil)
        #expect(MarqueePlan(textWidth: 100.4, viewWidth: 100) == nil, "within the 0.5 pt tolerance")
        #expect(MarqueePlan(textWidth: 100.6, viewWidth: 100) != nil)
        #expect(MarqueePlan(textWidth: 100, viewWidth: 0) == nil)
    }

    @Test func overflowBelowFortyPointsPlaysOnceAtFortyOrMoreLoops() {
        #expect(MarqueePlan(textWidth: 139.9, viewWidth: 100)?.kind == .once)
        #expect(MarqueePlan(textWidth: 140, viewWidth: 100)?.kind == .loop)
        #expect(MarqueePlan(textWidth: 300, viewWidth: 100)?.kind == .loop)
    }

    @Test func smallOverflowGlidesOverflowPlusEightAtLeastOnePointTwoSeconds() throws {
        let tiny = try #require(MarqueePlan(textWidth: 105, viewWidth: 100))      // 5 + 8 = 13 pt: 0.43 s -> 1.2 s
        #expect(tiny.shift == 13 && tiny.glide == 1.2 && abs(tiny.totalDuration - (2 * 1.2 + 1.5)) < 1e-9)
        let big = try #require(MarqueePlan(textWidth: 135, viewWidth: 100))       // 35 + 8 = 43 pt: 1.433 s
        #expect(abs(big.glide - 43.0 / 30.0) < 1e-9 && abs(big.totalDuration - (2 * 43.0 / 30.0 + 1.5)) < 1e-9)
    }

    @Test func longOverflowLoopsAtThirtyPointsPerSecondWithA24PointGapAtMostTwice() throws {
        let p = try #require(MarqueePlan(textWidth: 276, viewWidth: 100))
        #expect(p.loopDistance == 300 && abs(p.loopDuration - 10) < 1e-9 && p.loops == 2)
        #expect(abs(p.totalDuration - 2 * (10 + 0.6)) < 1e-9)
        #expect(p.frame(at: 5).offset == -150)                       // linear 30 pt/s
        #expect(p.frame(at: 10).offset == -300)                      // second copy lands on the start position
        #expect(p.frame(at: 10.6 + 5).offset == -150)                // second loop starts from the start again
        #expect(p.frame(at: 1000).offset == -300 && p.frame(at: -3).offset == 0)
    }

    @Test func framesHaveTheSixteenPointFadeAndReturnToRest() throws {
        let once = try #require(MarqueePlan(textWidth: 120, viewWidth: 100))
        #expect(once.frame(at: 0) == MarqueeFrame(offset: 0, fadeLeft: 0, fadeRight: 16))
        let end = once.frame(at: once.glide)
        #expect(end == MarqueeFrame(offset: -28, fadeLeft: 16, fadeRight: 0))
        #expect(once.frame(at: once.glide + 1.0) == end, "holds at the far end")
        #expect(once.frame(at: once.totalDuration) == MarqueeFrame(offset: 0, fadeLeft: 0, fadeRight: 16), "glides back")
        let mid = once.frame(at: once.glide / 2)
        #expect(abs(mid.offset + 14) < 0.001, "ease-in-out is half way at half time")
        let loop = try #require(MarqueePlan(textWidth: 300, viewWidth: 100))
        #expect(loop.frame(at: 0.15).fadeLeft > 0 && loop.frame(at: 0.15).fadeLeft < 16)
        #expect(loop.frame(at: 3).fadeLeft == 16 && loop.frame(at: 3).fadeRight == 16)
    }

    // MARK: The Core Animation timing (run by the render server, not the app)

    @Test func layerAnimationCarriesTheApprovedTiming() throws {
        let loop = try #require(MarqueePlan(textWidth: 276, viewWidth: 100))
        let l = try #require(MarqueeLayerView.animation(for: loop) as? CAKeyframeAnimation)
        #expect(l.keyPath == "transform.translation.x" && l.repeatCount == 2, "at most two loops")
        #expect(abs(l.duration - (10 + 0.6)) < 1e-9, "one loop = 300 pt at 30 pt/s plus the 0.6 s rest")
        #expect(l.values?.map { ($0 as! NSNumber).doubleValue } == [0, -300, -300] && l.calculationMode == .linear)
        #expect(abs(Double(truncating: l.keyTimes![1]) - 10 / 10.6) < 1e-9)
        let once = try #require(MarqueePlan(textWidth: 120, viewWidth: 100))
        let o = try #require(MarqueeLayerView.animation(for: once) as? CAKeyframeAnimation)
        #expect(o.repeatCount == 0 || o.repeatCount == 1, "plays once")
        #expect(abs(o.duration - once.totalDuration) < 1e-9 && abs(o.duration - (2 * 1.2 + 1.5)) < 1e-9)
        #expect(o.values?.map { ($0 as! NSNumber).doubleValue } == [0, -28, -28, 0], "glides overflow + 8 pt, holds, returns")
        #expect(o.timingFunctions?.count == 3, "eased glide, hold, eased return")
        // 1.2 s glide, 1.5 s hold, 1.2 s glide back: 3.9 s in all.
        let kt = try #require(o.keyTimes).map { $0.doubleValue }
        #expect(kt.count == 4 && kt[0] == 0 && kt[3] == 1)
        #expect(abs(kt[1] - 1.2 / 3.9) < 1e-9 && abs(kt[2] - 2.7 / 3.9) < 1e-9, "the hold lasts 1.5 s: \(kt)")
    }

    @Test func layerViewFollowsANewWidthOfTheSameName() throws {
        // Same text and text width, a different column width: the animation must be rebuilt for the new plan.
        let view = MarqueeLayerView(frame: NSRect(x: 0, y: 0, width: 170, height: 18))
        let a = try #require(MarqueePlan(textWidth: 200, viewWidth: 170))      // overflow 30: once, shift 38
        view.configure(text: "name", color: .black, plan: a)
        #expect(view.isAnimating)
        let first = try #require(view.runningAnimation as? CAKeyframeAnimation)
        #expect(first.values?.map { ($0 as! NSNumber).doubleValue } == [0, -38, -38, 0])
        let b = try #require(MarqueePlan(textWidth: 200, viewWidth: 180))      // overflow 20: shift 28
        view.configure(text: "name", color: .black, plan: b)
        let second = try #require(view.runningAnimation as? CAKeyframeAnimation)
        #expect(second.values?.map { ($0 as! NSNumber).doubleValue } == [0, -28, -28, 0], "the glide follows the new width")
        let c = try #require(MarqueePlan(textWidth: 200, viewWidth: 100))      // overflow 100: a loop
        view.configure(text: "name", color: .black, plan: c)
        let third = try #require(view.runningAnimation as? CAKeyframeAnimation)
        #expect(third.repeatCount == 2 && third.values?.count == 3)
    }

    @Test func measuredWidthsAreFoldedInOnEveryChange() throws {
        // First pass: the name is cut by an Update button (170 pt), 200 pt of text: it scrolls once.
        var w = MarqueeMeasure.apply(["view": 170, "text": 200], viewWidth: 0, textWidth: 0)
        #expect(w.viewWidth == 170 && w.textWidth == 200)
        let before = try #require(MarqueePlan(textWidth: w.textWidth, viewWidth: w.viewWidth))
        #expect(before.kind == .once)
        // The trailing control becomes a wider run status: the column shrinks, the plan is a loop now.
        w = MarqueeMeasure.apply(["view": 100, "text": 200], viewWidth: w.viewWidth, textWidth: w.textWidth)
        #expect(w.viewWidth == 100 && MarqueePlan(textWidth: w.textWidth, viewWidth: w.viewWidth)?.kind == .loop)
        // A narrower control: the name now fits and stops.
        w = MarqueeMeasure.apply(["view": 205, "text": 200], viewWidth: w.viewWidth, textWidth: w.textWidth)
        #expect(w.viewWidth == 205 && MarqueePlan(textWidth: w.textWidth, viewWidth: w.viewWidth) == nil)
        // The text itself changes (a renamed row), and jitter under 0.01 pt is ignored.
        w = MarqueeMeasure.apply(["view": 205.005, "text": 260], viewWidth: w.viewWidth, textWidth: w.textWidth)
        #expect(w.viewWidth == 205 && w.textWidth == 260)
        // Nothing measured yet: nothing changes.
        let same = MarqueeMeasure.apply([:], viewWidth: 205, textWidth: 260)
        #expect(same.viewWidth == 205 && same.textWidth == 260)
    }

    // MARK: Trigger rules

    @Test func triggerRules() throws {
        let p = MarqueePlan(textWidth: 300, viewWidth: 100)
        func go(_ plan: MarqueePlan? = p, hover: Bool = true, focus: Bool = false, open: Bool = false, reduce: Bool = false) -> Bool {
            MarqueeRules.shouldScroll(plan: plan, hoveringTextColumn: hover, focused: focus, detailsOpen: open, reduceMotion: reduce)
        }
        #expect(go())
        #expect(go(hover: false, focus: true), "keyboard focus triggers")
        #expect(!go(hover: false), "the pointer over Copy / Update (not the text column) does not")
        #expect(!go(nil), "a name that fits never scrolls")
        #expect(!go(open: true), "never while the details are open")
        #expect(!go(reduce: true), "Reduce Motion: no scrolling")
        #expect(MarqueeRules.helpTag(name: "Long", plan: p, reduceMotion: true) == "Long")
        #expect(MarqueeRules.helpTag(name: "Long", plan: p, reduceMotion: false) == nil)
        #expect(MarqueeRules.helpTag(name: "Short", plan: nil, reduceMotion: true) == nil, "help tag only for a truncated name")
    }

    @Test func plansAreMeasuredAgainWhenTheWidthChanges() throws {
        // A run status is wider than Update: the column shrinks, the plan changes; a wider column makes the name fit.
        let narrow = try #require(MarqueePlan(textWidth: 200, viewWidth: 170))
        let wider = MarqueePlan(textWidth: 200, viewWidth: 205)
        #expect(narrow.kind == .once && wider == nil)
        #expect(MarqueePlan(textWidth: 200, viewWidth: 100)?.kind == .loop && narrow != MarqueePlan(textWidth: 200, viewWidth: 100))
    }

    // MARK: Hosted window

    static func hosted(_ m: AppModel, forceHover: Bool, force: RowInteractionForce = RowInteractionForce(),
                       settleSeconds: Double = 5) async -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: AnyView(PopoverRoot(model: m).environment(\.marqueeForceHover, forceHover)
            .environment(\.rowInteractionForce, force)))
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 400, y: 300, width: 360, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.alphaValue = 0; window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        let deadline = Date().addingTimeInterval(settleSeconds)
        await WindowFitTests.settle(window, until: { Date() > deadline })
        return (window, host)
    }

    static func labels(_ e: Any, into out: inout [String], depth: Int = 0) {
        guard depth < 40 else { return }
        guard let o = e as? NSAccessibilityProtocol else { return }
        if let l = o.accessibilityLabel(), !l.isEmpty { out.append(l) }
        if let v = o.accessibilityValue() as? String, !v.isEmpty { out.append(v) }
        for c in o.accessibilityChildren() ?? [] { labels(c, into: &out, depth: depth + 1) }
    }

    static func marqueeViews(_ v: NSView) -> [MarqueeLayerView] {
        (v as? MarqueeLayerView).map { [$0] } ?? v.subviews.flatMap { marqueeViews($0) }
    }

    static func snapshot(_ host: NSView) -> Data? {
        host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    @Test func windowStaysThreeHundredSixtyWideBeforeDuringAndAfterAScroll() async {
        let m = Fixtures.securityModel(QAFixtures.longNames)
        let (window, host) = await Self.hosted(m, forceHover: true)
        defer { window.orderOut(nil) }
        let before = window.frame
        #expect(abs(before.width - 360) < 0.5)
        // The scroll starts 0.6 s after the (forced) pointer entry; sample while it runs.
        for ms in [300, 900, 1500, 2500] {
            try? await Task.sleep(for: .milliseconds(ms == 300 ? 300 : 600))
            window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded()
            #expect(abs(window.frame.width - 360) < 0.5 && abs(window.frame.minX - before.minX) < 0.5 && abs(window.frame.maxY - before.maxY) < 0.5,
                    "frame at +\(ms): \(window.frame) vs \(before)")
            #expect(host.fittingSize.width <= 360.5, "content ideal width \(host.fittingSize.width)")
        }
        let moving = Self.marqueeViews(host)
        #expect(moving.count >= 1 && moving.allSatisfy(\.isAnimating), "truncated names scroll (long ones loop for ~20 s): \(moving.count)")
        window.orderOut(nil)
    }

    @Test func securityRowLabelCarriesTheFullNameExactlyOnce() throws {
        let state = Fixtures.securityModel(QAFixtures.longNames).popoverState
        let rows = try #require(state.groups.first { $0.isSecurity }).rows
        for r in rows {
            let label = RowView.toggleLabel(r)
            #expect(label.components(separatedBy: r.name).count == 2, "\(r.name) appears once in: \(label)")
            #expect(label.contains(r.security!.accessibilityLabel))
        }
    }

    @Test func aNameThatFitsGetsNoMarqueeAndRestStaysTheOneLineText() async {
        let m = Fixtures.securityModel(QAFixtures.security)       // short names only
        let (window, host) = await Self.hosted(m, forceHover: true)
        defer { window.orderOut(nil) }
        let before = window.frame
        try? await Task.sleep(for: .milliseconds(1500))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(window.frame == before && host.fittingSize.width <= 360.5)
        #expect(Self.marqueeViews(host).isEmpty, "names that fit never get a marquee")
        let plan = MarqueePlan(textWidth: 40, viewWidth: 120)
        #expect(plan == nil)
    }

    // MARK: Hosted: what starts and stops a marquee

    /// Polls the main run loop until `cond` holds or `seconds` pass.
    static func wait(_ seconds: Double, until cond: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !cond() && Date() < deadline { try? await Task.sleep(for: .milliseconds(25)) }
    }

    static func running(_ host: NSView) -> Bool { let v = marqueeViews(host); return !v.isEmpty && v.allSatisfy(\.isAnimating) }

    static func otherWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        return w
    }

    @Test func onlyTheHostingWindowStopsAndRestartsAMarquee() async {
        let m = Fixtures.securityModel(QAFixtures.longNames)
        let (window, host) = await Self.hosted(m, forceHover: true, settleSeconds: 0.5)
        let other = Self.otherWindow()
        defer { window.orderOut(nil) }
        let nc = NotificationCenter.default
        await Self.wait(4) { Self.running(host) }
        #expect(Self.running(host), "precondition: the forced pointer starts the scroll")
        // Another window losing key changes nothing.
        nc.post(name: NSWindow.didResignKeyNotification, object: other)
        try? await Task.sleep(for: .milliseconds(400))
        #expect(Self.running(host), "another window's resign is ignored")
        // The hosting window losing key stops it.
        nc.post(name: NSWindow.didResignKeyNotification, object: window)
        await Self.wait(2) { Self.marqueeViews(host).isEmpty }
        #expect(Self.marqueeViews(host).isEmpty, "the popover window closing stops the scroll")
        // Another window becoming key does not bring it back.
        nc.post(name: NSWindow.didBecomeKeyNotification, object: other)
        try? await Task.sleep(for: .milliseconds(1500))
        #expect(Self.marqueeViews(host).isEmpty, "another window's become-key is ignored")
        // The hosting window becoming key again lets it run again.
        nc.post(name: NSWindow.didBecomeKeyNotification, object: window)
        await Self.wait(4) { Self.running(host) }
        #expect(Self.running(host), "the popover opening again can scroll again")
    }

    @Test func openDetailsStopAndBlockTheMarqueeOfThatRow() async {
        let adv = SecurityAdvisory(ids: ["CVE-2025-11111"], severity: .critical, summary: "Bad")!
        let item = UpdateItem(source: .npm, name: "@modelcontextprotocol/server-sequential-thinking", currentVersion: "2024.12.1",
                              latestVersion: "2025.7.1", advisories: [adv])
        let m = Fixtures.securityModel([SourceResult(target: .npm, items: [item])])
        let (window, host) = await Self.hosted(m, forceHover: true, settleSeconds: 0.5)
        defer { window.orderOut(nil) }
        await Self.wait(4) { Self.running(host) }
        #expect(Self.running(host), "precondition: the long security name scrolls while the details are closed")
        m.actions().toggleDetails(item.id)
        await Self.wait(3) { Self.marqueeViews(host).isEmpty }
        try? await Task.sleep(for: .milliseconds(1500))   // longer than the 0.6 s start delay
        #expect(Self.marqueeViews(host).isEmpty, "no marquee while the row's details are open")
        m.actions().toggleDetails(item.id)
        await Self.wait(4) { Self.running(host) }
        #expect(Self.running(host), "closing the details lets it scroll again")
    }

    @Test func theRowsOwnHoverAndFocusDecideWhetherTheNameScrolls() async {
        func runs(_ force: RowInteractionForce) async -> Bool {
            let m = Fixtures.securityModel(QAFixtures.longNames)
            let (window, host) = await Self.hosted(m, forceHover: false, force: force, settleSeconds: 0.5)
            defer { window.orderOut(nil) }
            await Self.wait(2.5) { Self.running(host) }      // start delay 0.6 s, so 2.5 s is plenty
            return Self.running(host)
        }
        #expect(await runs(RowInteractionForce()) == false, "no pointer and no focus: nothing scrolls")
        #expect(await runs(RowInteractionForce(columnHover: true)), "the pointer over the text column scrolls it")
        #expect(await runs(RowInteractionForce(columnFocus: true)), "keyboard focus on the row scrolls it")
        #expect(await runs(RowInteractionForce(rowHover: true)) == false, "the pointer over Update / Copy (not the text column) does not")
    }
}
