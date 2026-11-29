# Task 13: Retry from the log window and dark password panel

## Description
Two owner-reported UI bugs (2026-11-29), mockups approved the same day (`docs/mockups/menu.html` frame 12 `#f-retry`,
frame 8 `.alert.dark`; images `docs/mockups/retry.png`, `docs/mockups/password-dark.png`).

1. Retry in the log window starts the update but the window keeps the old snapshot (`AppModel.viewedLog` is set once by
   `viewLog`, `retryViewedItem` never changes it); progress shows only in the closed popover. Retry also does nothing,
   silently, while a run or check is in progress, and is shown even for a Done log.
2. The password panel hard-codes light colors (`PasswordPromptView`: ink/soft/gray, white field, black-alpha Cancel)
   while the real panel background follows the system: dark text on a dark panel in dark mode.

## Acceptance Criteria
- [x] Retry switches the window to the new attempt at once: Result "Updating…" with spinner, Retry replaced by a disabled "Updating…" button (12B)
- [x] Output appears in the window while the item runs (runner streams output into the item's log file; the window reloads it)
- [x] Finished: new result and full log; Done hides Retry and shows "Previous attempt: <result>"; failure/warning keeps Retry (12C)
- [x] Run or check in progress: Retry disabled with "Another run is in progress." (12D)
- [x] Password panel follows the system appearance with the frame 8 dark colors, light unchanged
- [x] Regression tests red before the fix, green after; full `swift test` green
- [x] Fidelity: new frames have specs and checks, `scripts/fidelity.sh` 0 FAIL; real windows checked via `--qa-open` in light and dark

## Handoff
- Done (2026-11-29, not committed): Retry follows the new attempt (AppModel.retryViewedItem/logRetry/follow loop, LogView footer states),
  core streams output into the log file (RunOptions.onOutput + LogStream, final write unchanged), password panel colors moved to Theme tokens
  (light unchanged). Tests: LogRetryTests, StreamingLogTests (red with the fix reverted, green with it); full swift test green (137 UI + 202 core).
- Previous-attempt note short form: LogContent.shortResult, e.g. "Warning (timed out)", "Failed (exit 243)", "Skipped", "Done".
- Fidelity: 15 frames; new specs menu-password-dark, menu-password-dark-wrong, menu-retry-running/-done/-blocked. No known divergences:
  the mockup footer got min-height 45px (same height with or without Retry, so the window never resizes) and the
  retry-done spec was re-extracted; `scripts/fidelity.sh` 15/15 frames 0 FAIL.
- Real app checked with `--qa-open password-preview|password-wrong|log-retry` in dark and light: log window 640x521 in all four states;
  password panel 300x296 (313 with the wrong-password line).
- Next step: none; released as 0.2.1 (owner asked to commit and release 2026-11-29).
- Blockers / open questions: none.

## Commits
- 33ec77f Release 0.2.1: Retry follows the new attempt, dark password panel

## Completion Notes
Closing audit (scoped, 2026-11-29): 10 serial mutants, 8 killed at first; M1 (deleting the instant switch to the
"Updating…" placeholder in `retryViewedItem`) survived, so `retrySwitchesToUpdatingBeforeTheRunnerEmitsAnything` was
added (red with the line deleted, 4 issues; green restored). M8 (the `readersDone` guard in the streaming timer) survives:
the timer is cancelled right after readers finish, so the race cannot be hit reliably, and `LogStream` (killed mutant M7)
already stops any late snapshot from overwriting the final log. Full `swift test` 138 UI + 202 core green.
Released 0.2.1: https://github.com/comdevx/bumpbar/releases/tag/v0.2.1 (assets: only the 0.2.1 dmg + checksum; `dist/*`
would also have uploaded the old 0.2.0 files, CLAUDE.md now names the files).
