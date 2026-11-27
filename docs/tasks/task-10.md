# Task 10: New-version notice

## Description
Tell the user when a newer Bumpbar release exists on GitHub; the user downloads it themselves (D-012).
Mockup: `docs/mockups/menu.html` frame 10 (`#f-selfupdate .pop`), approved by the owner on 2026-11-27;
spec `docs/mockups/spec/menu-selfupdate/`, preview `docs/mockups/selfupdate.png`.

## Acceptance Criteria
- [x] With every check (scheduled and "Check now") the app reads `https://api.github.com/repos/comdevx/bumpbar/releases/latest`; any failure shows nothing and keeps the last known result
- [x] Banner "Bumpbar X is available / You have Y" shows only when the release version is strictly newer by numeric components (0.10.0 > 0.9.0); unparsable, equal, older, draft or prerelease -> no banner
- [x] Download opens the release page in the browser; only `https://github.com/comdevx/bumpbar/releases/...` URLs are opened
- [x] x hides the banner for that version (persisted); a newer release shows it again
- [x] QA and demo launches make no network request (tested wiring)
- [x] The popover window follows the banner appearing and disappearing (WindowFitter)
- [x] `--qa-open popover-state=selfupdate`; fidelity frame `menu-selfupdate` at 0 FAIL, all other frames still 0 FAIL
- [x] `scripts/make-dmg.sh` refuses a version that already has a release or is not newer than the latest release
- [x] Tests: parser, version compare, model behaviour, wiring, window fit; real-API integration test behind `BUMPBAR_INTEGRATION=1`
- [x] The popover always shows a version line under the header (frame 11C) unless the banner shows: green check + "Bumpbar X · latest version" after a successful lookup that found no newer release, otherwise plain "Bumpbar X" (no lookup yet, offline, no fetcher, newer release dismissed); in every popover state
- [x] Fidelity frames populated, dark, updating, empty, many include the line (`vline`, `vline-icon`, `vline-text`) at 0 FAIL; popover height and window fit tests still pass
- [x] Verified in the real app (banner via QA state; real check against GitHub shows no banner for 0.1.0)

## Handoff
- Done: all criteria. Also fixed a test time bomb found on the way: the daily timer was armed at the absolute date from the injected clock, so `scheduledFireChecksAndRearms` failed once real time passed the fixture's "tomorrow 09:00" (2026-11-27); the timer now uses the interval left on the model's clock (regression test `armedTimerWaitsForTheModelClockInterval`, red: 5411 extra checks in 0.3 s, then green). Hardening after review: release page URLs with dot segments are rejected; the release is also looked up at launch (it is not persisted).
- Next step: none (released as v0.2.0 on 2026-11-27).
- Blockers / open questions: none.

## Commits

## Completion Notes
- Version line (owner chose mockup 11C on 2026-11-27): `swift test` 200 core + 118 UI passed (exit 0); fidelity 10 frames 0 FAIL. Real app (unmodified 0.1.0 build, not installed): "Bumpbar 0.1.0 · latest version" from the live GitHub lookup above 28 real updates; window 986 pt fitted its content. Height allowances raised for the line and banner (PopoverHeightTests 140 -> 163, window cap 140 -> 195).
- `swift test`: 200 core + 108 UI passed (exit 0). `BUMPBAR_INTEGRATION=1` real GitHub lookup passed. `scripts/fidelity.sh`: 10 frames, 0 FAIL (menu-selfupdate 7/7).
- Real app: a temporary 0.0.9 build (not installed) showed "Bumpbar 0.1.0 is available / You have 0.0.9" from the live GitHub release above 28 real updates; window fitted its content. Owner's installed app restarted afterwards.
- `scripts/make-dmg.sh --check-only` with 0.1.0: refused, exit 1, nothing built.
