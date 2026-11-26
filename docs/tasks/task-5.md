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
- [ ] Password panel driven end to end with a real SecureField (typed by the owner) in the real app
- [x] Single app instance: a second launch exits and focuses the first (abuse-table row moved from task 3)
- [x] E2E: tiny npm global installed at an old version, updated from the app, version checked, then uninstalled
- [ ] E2E password flow with the owner present; logs contain no password

## Testing Checklist
- [x] Every suite run and recorded
- [ ] Real app driven through the flows above

## Handoff
- Done so far: all items except the two owner-present ones (password panel in the real app, E2E password flow). QA hook: launch `~/Applications/Bumpbar.app/Contents/MacOS/Bumpbar --qa-password-check` with the normal app quit.
- Next step:
- Blockers / open questions:

## Commits

## Completion Notes

