# Task 5: App bundle, login item, schedule, notifications, end-to-end runs

## Description
`scripts/build-app.sh` (heavy-lock, LSUIElement, ad-hoc sign, install to ~/Applications), open at login, daily schedule + check on wake, notifications on new items, single instance, results JSON persistence.

## Context
- Plan: `docs/plans/2026-11-26-bumpbar.md` (approved 2026-11-26)
- Mockup: `docs/mockups/menu.html` (frames 1-9, approved 2026-11-26)
- Decisions: `docs/decisions.md`
- Depends on tasks 2-4.

## Acceptance Criteria
- [ ] `scripts/build-app.sh` builds and installs `~/Applications/Bumpbar.app` through heavy-lock
- [ ] Open at login toggle works (SMAppService status checked)
- [ ] Daily check fires at the set time; missed run checked on wake
- [ ] Notification posted only when new items appear
- [ ] Last results restored after relaunch
- [ ] Gear button opens a menu: Settings…, Quit Bumpbar (D-009); Quit during a run asks to confirm
- [ ] Password panel driven end to end with a real SecureField (typed by the owner) in the real app
- [ ] Single app instance: a second launch exits and focuses the first (abuse-table row moved from task 3)
- [ ] E2E: tiny npm global installed at an old version, updated from the app, version checked, then uninstalled
- [ ] E2E password flow with the owner present; logs contain no password

## Testing Checklist
- [ ] Every suite run and recorded
- [ ] Real app driven through the flows above

## Handoff
- Done so far:
- Next step:
- Blockers / open questions:

## Commits

## Completion Notes

