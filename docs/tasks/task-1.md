# Task 1: Spike: askpass without a terminal, mas root path, notifications and login item

## Description
Answer the open questions of plan milestone 1 by real runs on this Mac before any app code is written.

## Context
- Plan: `docs/plans/2026-11-26-bumpbar.md` (approved 2026-11-26)
- Mockup: `docs/mockups/menu.html` (frames 1-9, approved 2026-11-26)
- Decisions: `docs/decisions.md`

## Acceptance Criteria
- [ ] `sudo -A -k true` from a process with no tty, with `SUDO_ASKPASS` pointing at a helper, gets the password from the helper (owner types it once)
- [ ] Two separate sudo processes in one run: confirm whether the second calls askpass again (decides how often the in-memory cache is used)
- [ ] Wrong password: confirm how many times sudo calls askpass before failing and the exit code
- [ ] Cancel (helper exits non-zero): confirm sudo's exit code and message
- [ ] Homebrew passes `-A` with `SUDO_ASKPASS` set: verified on a real brew command that calls sudo (a pkg cask upgrade if one is outdated; otherwise recorded as not testable now)
- [ ] mas: installed with `brew install mas`; `mas outdated --json` output captured as a fixture; how `mas update` gets root without a tty (SUDO_ASKPASS, `sudo -A mas`, or prior `sudo -A -v`)
- [ ] A locally built, ad-hoc signed `.app` (LSUIElement) can post a `UNUserNotificationCenter` notification and register with `SMAppService.mainApp`
- [ ] Findings written into the plan (Password broker, Sources) and `docs/decisions.md`

## Implementation Notes
- Spike code lives in the scratchpad, not the repo; only findings and fixtures come back.
- Owner must be present for the password steps.

## Testing Checklist
- [ ] Each criterion above backed by a recorded command and its output

## Handoff
- Done so far:
- Next step:
- Blockers / open questions:

## Commits

## Completion Notes

