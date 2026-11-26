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
- [ ] Owner shown the side-by-side images; divergences fixed or approved by the owner

## Testing Checklist
- [x] Render tests green
- [x] Real app launched, menu bar icon and popover screenshotted

## Handoff
- Done so far: views, AppModel, password prompter, app entry, fidelity gate (scripts/fidelity.sh); all 9 frames 0 failing keys; owner review pending.
- Next step: owner review of side-by-side images; then task 5.
- Blockers / open questions:

## Commits

## Completion Notes

