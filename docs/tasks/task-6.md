# Task 6: Project CLAUDE.md and README

## Description
Project `CLAUDE.md` (build/test commands, heavy-lock rule, password rules, never greedy) and a short README (build, install, where logs live).

## Context
- Plan: `docs/plans/2026-11-26-bumpbar.md` (approved 2026-11-26)
- Mockup: `docs/mockups/menu.html` (frames 1-9, approved 2026-11-26)
- Decisions: `docs/decisions.md`

## Acceptance Criteria
- [x] `CLAUDE.md` written in English, commands verified by running them
- [x] README with build, install, logs location

## Handoff
- Done: all criteria.
- Next step: none.
- Blockers / open questions: none.

## Commits

## Completion Notes
CLAUDE.md and README.md written in English. Commands verified 2026-11-26 in the task-6 worktree: `swift test` (184 + 73 passed), `scripts/fidelity.sh` (all 9 frames 0 FAIL), `bumpbar-sudo-manual --brew-cask ';x'` rejects the token (exit 2); `scripts/build-app.sh`, the integration/sudo/e2e gates and `--qa-password-check` were run earlier the same day (tasks 2, 3, 5). Also ignored `.claude/` (worktrees).

