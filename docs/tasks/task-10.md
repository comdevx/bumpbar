# Task 10: New-version notice

## Description
Tell the user when a newer Bumpbar release exists on GitHub; the user downloads it themselves (D-012).
Mockup: `docs/mockups/menu.html` frame 10 (`#f-selfupdate .pop`), approved by the owner on 2026-11-27;
spec `docs/mockups/spec/menu-selfupdate/`, preview `docs/mockups/selfupdate.png`.

## Acceptance Criteria
- [ ] With every check (scheduled and "Check now") the app reads `https://api.github.com/repos/comdevx/bumpbar/releases/latest`; any failure shows nothing and keeps the last known result
- [ ] Banner "Bumpbar X is available / You have Y" shows only when the release version is strictly newer by numeric components (0.10.0 > 0.9.0); unparsable, equal, older, draft or prerelease -> no banner
- [ ] Download opens the release page in the browser; only `https://github.com/comdevx/bumpbar/releases/...` URLs are opened
- [ ] x hides the banner for that version (persisted); a newer release shows it again
- [ ] QA and demo launches make no network request (tested wiring)
- [ ] The popover window follows the banner appearing and disappearing (WindowFitter)
- [ ] `--qa-open popover-state=selfupdate`; fidelity frame `menu-selfupdate` at 0 FAIL, all other frames still 0 FAIL
- [ ] `scripts/make-dmg.sh` refuses a version that already has a release or is not newer than the latest release
- [ ] Tests: parser, version compare, model behaviour, wiring, window fit; real-API integration test behind `BUMPBAR_INTEGRATION=1`
- [ ] Verified in the real app (banner via QA state; real check against GitHub shows no banner for 0.1.0)

## Handoff
- Done: mockup approved, spec extracted.
- Next step: implementation.
- Blockers / open questions: none.

## Commits

## Completion Notes
