# Task 14: Major updates one at a time, check progress, auto re-check of stale results

## Description
Owner requests (2026-11-29), mockups approved the same day: `docs/mockups/menu.html` frame 13 `#f-major`
(`docs/mockups/major.png`) and frame 14 `#f-checking` (`docs/mockups/checking.png`). Decision D-013.

1. Major npm/pnpm rows: Update button (single item) + copy-command icon; always grouped in a collapsible
   "N major updates · update one at a time" row (collapsed by default, remembered), short and long lists alike.
   Today the row only appears above 15 items, so short lists show every major row and cannot collapse.
2. Check progress: the subtitle names the source being checked and its position ("Checking npm… · 3 of 7"); after
   10 s on one source the elapsed seconds are added. Today it only says "Checking…" (macOS check 39 s here, up to 3 min).
3. Opening the popover starts a check when the last check is older than 1 hour.

## Acceptance Criteria
- [x] Major row Update runs only that item; Update group / Update all still exclude majors
- [x] Majors collapsible in short and long lists, collapsed by default, state persisted
- [x] Subtitle shows source + position during a check, elapsed seconds after 10 s on one source
- [x] Stale-results auto check on popover open (1 h): rapid open/close during a check starts exactly one check;
      closing the popover does not cancel a check; a finished or failed check resets the 1 h window (no loop);
      no auto check during an update run; a last-check time in the future counts as stale
- [x] Copy feedback (frame 15 `#f-copied`, approved 2026-11-29): copy icon -> green check for 1.5 s; log window text copy buttons read "Copied" for 1.5 s at constant width
      (evidence: `CopyFeedbackTests` 6 tests red (14 issues) with `showCopied` disabled, green after; injected `pause` in AppModel, no sleeps;
      full `swift test` 206 tests green; fidelity 20 frames 0 FAIL, new `copied-row`; real app: click at the copy icon -> green check in screenshot,
      gone after 2 s, `pbpaste` = `npm install -g @musistudio/claude-code-router@3.1.6`)
- [x] Popover stays anchored under the menu bar icon when the icon moves while it is open (bug 2026-11-29: icon width changes busy -> badge after a run, popover kept its old x; QA repro item 966->948, window stayed 967)
      (fix: `WindowFitter` with `statusItemWindow` (popover only) records popover x - status item x when the popover opens,
      observes the status item window's move/resize and moves the popover by the same delta, clamped to the screen's visible
      frame; pure `WindowFitter.anchoredFrame`. Evidence: `PopoverAnchorTests` 7 tests red (8 issues) with the anchoring
      stubbed to the old keep-x behaviour, green after; full `swift test` 178 + 206 tests green; fidelity 20 frames 0 FAIL;
      real app via Accessibility: `updating>finished` item 901,37 -> 883,54, window 902 -> 884; `checking-slow>list` item
      902,36 -> 883,54, window 903 -> 884; `list>many` item 883,54 -> 882,55, window 884 -> 883; close + reopen keeps +1)
- [x] Tests red before / green after where behaviour changed; full `swift test` green
- [x] Fidelity: specs for frames 13A/13B/14A/14B, `scripts/fidelity.sh` 0 FAIL; real popover checked (Accessibility frames)

## Handoff
- Done: mockups approved, D-013 recorded; implemented (single-major run via `RunPlanner.plan` + `allowMajor`, majors row in every list,
  persisted open state, per-source check progress with elapsed seconds, auto check on popover open via `WindowFitter.onShow`);
  frames 1 and 9 updated for D-013, frames 13/14 specs + fidelity cases (19 frames, 0 FAIL); QA states major, major-open, checking, checking-slow.
- Next step: none (closed 2026-11-29).
- Blockers / open questions: none.

## Commits
- 1ae9532 Release 0.3.0 (all task 14 work)
- (close commit) SourceChecker.checkAll progress-callback test from the closing audit

## Completion Notes
- Released as 0.3.0 (GitHub release v0.3.0, dmg checksum verified after download).
- Closing test-integrity audit: 18 mutants, 13 killed. One real gap fixed: nothing tested that the real
  `SourceChecker.checkAll` calls `started` per target before its commands (the progress subtitle depends on it); new test
  `checkAllAnnouncesEachTargetBeforeItsCommands`, red with the call removed (3 issues), green with it.
  Four survivors are equivalent or redundant guards: `allowMajor && notifyOnly == .major` (macOS refused one line earlier,
  `NotifyReason` has only major/macOS); `canRunAlone`'s macOS clause (macOS items always carry `notifyOnly == .macOS`);
  `popoverOpened`'s `!isRunning` (`checkNow` and `beginCheck` refuse during a run, test still sees no check); the
  copied-row id check (the cancelled stale wait already returns; removing both guards fails the tests).
- Final `swift test`: 178 + 207 tests green, exit 0; fidelity 20 frames 0 FAIL.
