import Testing
import SwiftUI
import AppKit
import BumpbarCore
@testable import BumpbarUI

/// Regression: the MenuBarExtra window sizes itself from the hosted view's fitting size, so the popover must report
/// a height capped at header + filter + maxListHeight + footer from the very first layout pass, and must follow
/// later content changes.
@MainActor
struct PopoverHeightTests {
    static let maxList: CGFloat = 400

    /// 39 expanded items, far taller than `maxList`.
    static var longResults: [SourceResult] {
        let brew = (1...30).map { item(.homebrewFormula, "formula\($0)", "1.0.\($0)", "1.1.\($0)") }
        return [target(.homebrew, brew), target(.appStore, [Fixtures.telegram, Fixtures.magnet]),
                target(.npm, [Fixtures.playwrightMcp, Fixtures.firebase, Fixtures.playwright, Fixtures.npmMajor, Fixtures.nestMajor]),
                target(.macOS, [Fixtures.macTahoe, Fixtures.mac27])]
    }

    static func longState() -> PopoverState { Fixtures.model(results: longResults).popoverState }

    static func settle() {
        for _ in 0..<5 { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    static func host(_ state: PopoverState) -> NSHostingView<PopoverView> {
        NSHostingView(rootView: PopoverView(state: state, maxListHeight: maxList))
    }

    /// Natural height without a limit, to prove the fixture really exceeds the cap.
    static func naturalHeight(_ state: PopoverState) -> CGFloat {
        let v = NSHostingView(rootView: PopoverView(state: state, maxListHeight: nil))
        v.layoutSubtreeIfNeeded(); settle()
        return v.fittingSize.height
    }

    @Test func firstPassAndSettledHeightsAreCapped() {
        let state = Self.longState()
        let natural = Self.naturalHeight(state)
        let limit = Self.maxList + 163 + 2   // list cap + header, version line (22.3), filter and footer allowance
        #expect(natural > limit + 200, "fixture must be much taller than the cap (natural \(natural))")

        let v = Self.host(state)
        let first = v.fittingSize.height
        #expect(first <= limit, "first pass must not be the full natural height (first \(first), natural \(natural))")
        Self.settle()
        let settled = v.fittingSize.height
        #expect(settled <= limit, "settled \(settled)")
        #expect(abs(first - settled) < 1, "first \(first) vs settled \(settled)")
        #expect(settled > Self.maxList, "list should fill the cap, got \(settled)")
    }

    @Test func windowShrinksWhenContentShrinks() {
        let v = Self.host(Self.longState())
        Self.settle()
        let tall = v.fittingSize.height
        v.rootView = PopoverView(state: Fixtures.populated(), maxListHeight: Self.maxList)
        Self.settle()
        let short = v.fittingSize.height
        let natural = Self.naturalHeight(Fixtures.populated())
        #expect(short < tall)
        #expect(abs(short - min(natural, Self.maxList + 163)) < 4 || short <= natural + 1, "short \(short) natural \(natural)")
    }
}
