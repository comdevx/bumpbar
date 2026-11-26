# Task 8: Bug sweep: windows whose frame does not follow their content

## Description
After task 7 the owner still saw sizing problems in other windows. All windows were swept in the real app with the QA launch argument `--qa-open` (see CLAUDE.md).

## Findings
- Popover: the MenuBarExtra window grows with its content but never shrinks (long list -> empty 704 -> 704; filter 704 -> 704; also after reopening). Fixed with `WindowFitter` (Sources/BumpbarUI/WindowFit.swift), attached in `PopoverRoot`.
- Password panel: sized once from `fittingSize`; grew by luck of the hosting view minimum size, never shrank (313 -> 312 instead of 296 when the "Wrong password" line went away). Fixed with the same `WindowFitter`. Not reachable in the normal flow (every prompt builds a new panel), found with `--qa-open password-wrong`.
- Settings and log windows: no bug (frames equal content, hint row and log swaps do not change the frame).

## Acceptance Criteria
- [x] Regression tests `WindowFitTests`, `PasswordPanelFitTests` red without the fitter, green with it
- [x] Real app measured per window and state (see the task report)
- [x] `scripts/fidelity.sh` 0 FAIL on 9 frames, `swift test` green

## Handoff
- Done: all criteria. Not committed (owner asked).
