# Task 16: Security fixes: badge, notification, inline advisory details

## Description
Owner request (2026-12-01): notify when the latest update closes a disclosed vulnerability, and let the owner
open the details. Plan: `docs/plans/2026-12-01-security-fixes.md` (section "Approved changes" wins). Decision
D-014; product decisions in `docs/product.md`. Mockup approved 2026-12-01: `docs/mockups/menu.html` frames 16
(inline variant), PNGs `docs/mockups/security/`, review rounds in `docs/mockups/rounds/`.

## Acceptance Criteria
- [x] Core: npm/pnpm (npm bulk), uv (GitHub by name@version, PyPI cross-check, NVD severity fallback), macOS
      security-only detection; badge rule; links from validated ids only; text sanitised; lookup failure keeps previous,
      never fails a source; concurrent lookups, 20 s deadline, GitHub/NVD fail-fast (review M1-M3, L1-L7 fixed red->green)
- [x] Persistence: advisories in `last-results.json` (old files load, re-validated on decode); notified keys per item
- [x] Popover: "Security fixes" group, capsule, "· major", whole-row inline details, run state per 16L (non-run security
      rows stay with a disabled Update, source prefix kept); "Update group" runs only its visible rows; RESTART grey and
      "Software Update" on every macOS row
- [x] Notification copy + once-per-advisory dedupe + notify toggle; click handler opens the popover (unit); real banner
      seen in the e2e ("1 security fix" / "ms · 3 other updates"). Real click: owner clicked the real "1 security fix"
      notification in Notification Center on 2026-12-01 and the popover opened (confirmed by the owner)
- [x] QA/demo launches never call advisory endpoints (wiring tests); QA states security, security-open, security-macos,
      security-many, security-run, security-failed, security-after
- [x] Tests: final self-run 2026-12-01 `swift test` 340 + 231 passed (exit 0); `BUMPBAR_INTEGRATION=1`
      AdvisoryIntegrationTests 6 passed against the real endpoints
- [x] Fidelity: `scripts/fidelity.sh` 30 frames, 0 FAIL (10 new security frames, 6 regenerated)
- [x] Real app: frames via Accessibility grow and shrink back (security-macos 535 -> 640/601 -> 535, top edge fixed),
      light and dark; row press and advisory links open the right URLs; real e2e with `ms@0.7.0` (HIGH,
      GHSA-3fx5-fwvr-xrjg), uninstalled afterwards; jobs-review ship: must-fixes (16L run state, light-mode check) done
- [x] Test-integrity audit (scoped): GAPS -> the 4 test gaps closed (QA states, cap boundary, NVD 429 x2, macOS title
      fallback, detail-prune test); remaining by design: SwiftUI button closures and the UNNotificationResponse
      callback are covered by real-app presses, not unit tests

## Handoff
- Done (2026-12-01): phases 1 and 2, the owner-confirmed notification click, the follow-up (row chevron, full
  summaries, long-name truncation fix, hover marquee in Core Animation); closed by the owner and released as 0.4.0.
- macOS security-only detection stays fixture-only until Apple ships one.
- Blockers / open questions: none.

## Phase 2 (UI) notes, 2026-12-01

Interaction inventory of the new controls (logic = real `AppModel` handler through `PopoverActions`; wiring = the actions
struct the view calls; the SwiftUI Button -> closure link itself is a real-app press):

| control | state | instant effect | final effect | test |
|---|---|---|---|---|
| security row (whole text column), `security-row-<id>` | closed | details appear under the row, capsule row keeps hover | one row open at a time | `SecurityUITests.rowToggleOpensAndClosesTheDetails`, `onlyOneRowIsOpenAtATime`, hosted window grow/shrink; real app press |
| same | open | details collapse, window shrinks back to the earlier height | not persisted | `detailsAreNotPersistedAndIgnoreUnknownRows`, `hostedWindowGrowsWithTheDetailsAndShrinksBackExactly` |
| same | run shows status rows | not a control (no toggle) | n/a | `detailsCloseWhenARunStartsAndTheRowsAreStatusRows` |
| advisory id link | details open | system opens the URL built from the validated id | n/a | `advisoryLinkOpensTheUrlBuiltFromTheValidatedId`, `advisoryLinkIgnoresUnknownItemsAndAdvisories` |
| "Apple security releases" link | macOS details open | opens support.apple.com/en-us/100100 | n/a | `appleSecurityReleasesLinkOpensApplesPage` |
| "Software Update" (every macOS row) | idle | opens System Settings > Software Update, never runs | n/a | `softwareUpdateActionOpensSoftwareUpdateAndNeverRuns` |
| popover closes (resign key) | details open | details closed for the next open | n/a | `closingThePopoverClosesTheDetails`, `losingKeyClosesTheDetailsOfTheHostedPopover` |
| row leaves (update done / new check) | details open | details closed | row gone | `detailsCloseWhenTheRowLeavesAfterAnUpdate`, `detailsCloseWhenANewCheckNoLongerOffersTheRow` |
| notification click (task 15 row N1) | any | popover opens | n/a | `notificationClickOpensThePopover` (delegate callback itself needs a real `UNNotificationResponse`: not constructible, real-app only) |

Decisions made while building: "Update group" runs only the rows visible in that group; items that moved to "Security fixes"
are excluded (what you see is what runs; the group count already excludes them). Security safe rows still run via their own
Update and via "Update all" (`updateGroupRunsOnlyTheRowsVisibleInThatGroup`). The footer note says "1 asks for password" for
one item (the approved mockup frames 16A-16W say so); the run state shows only items that run (a skipped major security row
is not listed, unlike the 16L mockup where `next` stays with a dimmed Update; to be reported to the owner).
The `security-many` fixture cannot reach the mockup's "Update all (22) / 15 skipped": the 16G rows it lists give 24 runnable
and 13 skipped (9 npm majors, next, pnpm, 2 macOS), so the mockup counts contradict its own list; fixture left as is.

## Follow-up 2026-12-01: row cue, long names
Owner feedback after trying the real app: "nothing tells you the row can be clicked". Mockup rounds (jobs-review: 2 rounds
for the cue, 2 for scrolling, then owner): leading chevron 16X-C approved (A trailing chevron and B text cue rejected);
summaries unclamped; long names scroll on hover (`docs/mockups/marquee.html`, approved). Decisions in `docs/product.md`.
- Chevron on every security row (rotated when open), version line indented under the name, status rows keep the indent
  without a chevron; rows outside a run can open during the run (16Y-D); row reports expanded/collapsed.
- Bug found in the real app: long names pushed the capsule under "Software Update" (`PopoverView.swift` name was
  `fixedSize`); fixed for every row type, regression test red (9 overlaps) -> green; QA state `long-names`.
- Marquee (`Marquee.swift`): hover on the text column only, small overflow glides once, long loops at most twice, fade,
  never while open, Reduce Motion help tag; window stays 360 wide (real frame unchanged during scroll).
  CPU: the first version (TimelineView) cost 27.5% avg while scrolling; `sample` showed every SwiftUI-driven animation
  re-diffs the whole popover display list per frame (moving the measurement out and fixing the mask did not help). Now a
  `CATextLayer` + `CAKeyframeAnimation` runs in the render server: 0.06% avg, 1.3% peak, 0% at rest (same method).
- Self-run: `swift test` 249 + 340 passed (exit 0); `scripts/fidelity.sh` 30 frames, 0 FAIL (exit 0).
- Scoped test audit of the follow-up: GAPS, 21/30 mutants killed; the gaps closed with red->green proof (once keyTimes,
  re-measure, own-window key handling, open details block the marquee, hover/focus wiring). Left open: P03
  `layoutPriority(-1)` is an equivalent mutant (tags are fixedSize); P08/P12 accessibility value / hidden chevron cannot be
  read from a hosted window (checked by structure only).
- Final self-run (version 0.4.0): `swift test` 255 + 340 passed (exit 0); `scripts/fidelity.sh` 30 frames, 0 FAIL;
  real app `long-names`: hovering the name scrolls it, hovering Update does not, frame 933,35 360x640 unchanged.
