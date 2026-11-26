# Task 2: Core: sources, parsers, policy, fixtures, tests

## Description
SwiftPM package with `BumpbarCore`: check commands per source, parsers, major-bump policy, cask filtering, name allowlist, run ordering, next-run computation.

## Context
- Plan: `docs/plans/2026-11-26-bumpbar.md` (approved 2026-11-26)
- Mockup: `docs/mockups/menu.html` (frames 1-9, approved 2026-11-26)
- Decisions: `docs/decisions.md`
- Depends on task 1 (mas JSON fixture, mas root path).

## Acceptance Criteria
- [x] Package layout: `BumpbarCore`, `Bumpbar`, `bumpbar-askpass` targets; `swift build` and `swift test` green via heavy-lock
- [x] Fixtures captured from this Mac: brew outdated, npm, pnpm, rustup check, softwareupdate -l, cask JSON (pkg, installer sudo, stale, bad install time like anydesk), mas outdated
- [x] Parsers for every source with unit tests on the fixtures
- [x] Major policy (first component increases; 0.0.x not major), macOS always notify only, "Update all" excludes notify-only items
- [x] Homebrew: never greedy, stale casks dropped, per-token cask info, one broken cask does not hide the rest
- [x] Name allowlist `^[A-Za-z0-9@/._+-]+$` with hostile-name tests
- [x] Run ordering: safe items in group order, password items last
- [x] Next-run computation (daily time, missed run on wake) tested
- [x] Integration test: real read-only check commands through the real parsers

## Implementation Notes
- Fixed PATH from the plan; Process with argv only, timeouts.

## Testing Checklist
- [x] `swift test` output recorded
- [x] Integration run against the real tools recorded

## Handoff
- Done so far:
- Next step:
- Blockers / open questions:

## Commits

## Completion Notes

