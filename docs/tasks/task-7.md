# Task 7: Bug: popover window taller than its content, floating below the menu bar

## Description
With 39 updates the MenuBarExtra window was 360x1018 at y=35 on a 982 pt screen; the ~700 pt content was centred in it, leaving a transparent band under the menu bar and clipping the bottom (owner screenshot 2026-11-26 22:11).

## Root cause
`HeightLimitedScroll` (Sources/BumpbarUI/PopoverView.swift) measured the natural height in a first pass with `natural = 0`, so the full content went to the hosting view; the window sized to it and never shrank after the switch to the capped ScrollView.

## Fix
Single deterministic pass: `ScrollView { content }.scrollBounceBehavior(.basedOnSize).frame(maxHeight:).fixedSize(horizontal: false, vertical: true)`.

## Acceptance Criteria
- [x] Regression test `PopoverHeightTests` red on the old code (first pass 856 vs limit 542), green after
- [x] Fidelity gate 0 FAIL on all 9 frames
- [x] Real app: window 360x704 at y=35 on two openings (was 360x1018), flush under the menu bar, list scrolls (verified by me with an Accessibility-opened popover and a screenshot)
- [x] `swift test` green (184 core + 75 UI)

## Handoff
- Done: all criteria.
- Next step: none.
- Blockers / open questions: none.

## Commits

## Completion Notes
Off-screen hosting cannot reproduce the window itself; the real-app measurement is the proof.
