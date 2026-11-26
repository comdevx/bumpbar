# Task 5: App bundle, login item, schedule, notifications, end-to-end runs

## Description
`scripts/build-app.sh` (heavy-lock, LSUIElement, ad-hoc sign, install to ~/Applications), open at login, daily schedule + check on wake, notifications on new items, single instance, results JSON persistence.

## Context
- Plan: `docs/plans/2026-11-26-bumpbar.md` (approved 2026-11-26)
- Mockup: `docs/mockups/menu.html` (frames 1-9, approved 2026-11-26)
- Decisions: `docs/decisions.md`
- Depends on tasks 2-4.

## Acceptance Criteria
- [x] `scripts/build-app.sh` builds and installs `~/Applications/Bumpbar.app` through heavy-lock
- [x] Open at login toggle works (SMAppService status checked)
- [x] Daily check fires at the set time; missed run checked on wake
- [x] Notification posted only when new items appear
- [x] Last results restored after relaunch
- [x] Gear button opens a menu: Settings…, Quit Bumpbar (D-009); Quit during a run asks to confirm
- [x] Password panel driven end to end with a real SecureField (typed by the owner) in the real app
- [x] Single app instance: a second launch exits and focuses the first (abuse-table row moved from task 3)
- [x] E2E: tiny npm global installed at an old version, updated from the app, version checked, then uninstalled
- [x] E2E password flow with the owner present; logs contain no password

## Testing Checklist
- [x] Every suite run and recorded
- [ ] Real app driven through the flows above

## Owner-present and real-app runs (2026-11-26)
- `~/Applications/Bumpbar.app/Contents/MacOS/Bumpbar --qa-password-check`, owner typed into the real panel once: Item status done, panel shown 1 time, files containing the password: 0, RESULT: PASS, no sudo creds left, app exited.
- Bug found right after: the QA run saved its one-item result over the real last-results.json, so the normal app showed "Everything is up to date". Regression test `ResultsPersistenceModeTests` (red: compile failure, missing `persistsResults`; green after fix): QA and demo launches no longer persist results. Verified in the reinstalled app: QA run cancelled with Escape -> item Skipped, last-results.json unchanged (14:06:04Z, 39 items).
- Real check from the app (refresh clicked via CGEvent): 39 items across 7 sources; the app posted a "new updates" notification (usernoted "Delivering ... com.local.bumpbar"), but the app's notification permission is Denied (the permission banner during the agent's run was never accepted), so it is not shown as a banner.

## Handoff
- Done so far: all items except the two owner-present ones (password panel in the real app, E2E password flow). QA hook: launch `~/Applications/Bumpbar.app/Contents/MacOS/Bumpbar --qa-password-check` with the normal app quit.
- Next step:
- Blockers / open questions:

## Commits

## Completion Notes

