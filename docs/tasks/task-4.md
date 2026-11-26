# Task 4: SwiftUI views per mockup frames 1-9

## Description
MenuBarExtra (window style) popover, updating state, empty state, settings window, log window, password prompt, many-updates layout, icon states.

## Context
- Plan: `docs/plans/2026-11-26-bumpbar.md` (approved 2026-11-26)
- Mockup: `docs/mockups/menu.html` (frames 1-9, approved 2026-11-26)
- Decisions: `docs/decisions.md`
- Depends on tasks 2 and 3.

## Acceptance Criteria
- [x] Frame 1 populated, 2 dark, 3 updating, 4 empty, 5 settings, 6 log window, 7 icon states, 8 password prompt, 9 many updates
- [x] Each frame rendered from fixture state with `ImageRenderer` in a test and placed side by side with the mockup frame PNG
- [x] Measurement table (popover width 360, fonts 13/11, row height, paddings) mockup vs render
- [x] Owner shown the side-by-side images; divergences fixed or approved by the owner

## Testing Checklist
- [x] Render tests green
- [x] Real app launched, menu bar icon and popover screenshotted

## Handoff
- Done: all criteria, owner approved.
- Next step: task 5.
- Blockers / open questions: none.

## Commits
- e7ae8be BumpbarUI views, app model, password panel, fidelity harness

## Completion Notes
Owner approval 2026-11-26: all 9 side-by-side images approved, including 4 accepted visual differences: SF Symbols for gear/refresh instead of the mockup's drawn icons; log lines wrap at '/' or spaces (mockup: break-all); RESTART tag shown whole (mockup clips it); real system title bars on Settings/Log windows. Fidelity gate (scripts/fidelity.sh, 2 pt tolerance): all frames 0 FAIL (populated 28, dark 12, updating 11, empty 4, settings 12, log 11, icons 3, password 6, many 9). Fix found during my review: long names were truncated ("macOS Tahoe 26....") although rects passed -> name keeps full width, line clamps its reported width. `swift test`: 178 core + 46 UI passed. Real app launched, menu bar icon and popover screenshotted by the agent. Follow-ups for task 5: Quit lives in a gear-button menu (Settings…, Quit Bumpbar) per owner (D-009); password panel is a key .modalPanel, not runModal; real SecureField not driven end to end yet.

