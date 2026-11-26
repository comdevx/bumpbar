# Task 3: Runner, logs, password broker, tests

## Description
Serial job runner, per-item log files with 30-day retention, the askpass helper and the in-app password broker (Unix socket, per-run token, peer uid check).

## Context
- Plan: `docs/plans/2026-11-26-bumpbar.md` (approved 2026-11-26)
- Mockup: `docs/mockups/menu.html` (frames 1-9, approved 2026-11-26)
- Decisions: `docs/decisions.md`
- Depends on tasks 1 and 2.

## Acceptance Criteria
- [x] Serial queue: no check during an update, no second run, double Update ignored
- [x] Timeouts: hung tool marks only that item/source as error
- [x] Logs in `~/Library/Logs/Bumpbar/`, one file per item per run, older than 30 days removed
- [x] `bumpbar-askpass` helper + broker: token and uid checked, refused outside a run, password cached for the run, wiped at end/Stop/quit
- [x] Wrong password: re-prompt up to 3 tries, then remaining password items Skipped
- [x] Cancel = Skipped, not Failed; later items not prompted again
- [x] Interrupted run: unfinished items marked Interrupted on next launch
- [x] App Store: after `mas update`, re-check `mas outdated` + `mdfind 'kMDItemAppStoreAdamID == <id>'`; still outdated or duplicate copies -> warning with paths, not Done (task 1 finding)
- [x] App Store network errors (NSURLErrorDomain -1200, "No bag entry") -> "App Store unreachable - check VPN or connection"
- [x] Installer notes such as "The install requires logging out now." shown on the item (xquartz spike)
- [x] Timeout kills the whole process group (brew/npm children can keep the output pipes open after the parent is killed); test with a child that holds the pipe
- [ ] Every row of the plan's abuse table has a passing test
- [ ] Opus review of broker and runner, findings fixed

## Testing Checklist
- [x] `swift test` output recorded
- [ ] Real `sudo -A -k true` twice in one run with the owner typing once; logs scanned for the password

## Owner-present runs
- 2026-11-26 17:3x, commit cf3d5ed + absolute-helper-path fix: `.build/debug/bumpbar-sudo-manual` -> both `sudo -A -k /usr/bin/true` items done, password prompts shown: 1, password found in logs: no, broker wiped: true, no sudo creds left afterwards. Must be re-run after the review fixes (peer verification changes the request path).

## Handoff
- Done so far:
- Next step:
- Blockers / open questions:

## Commits

## Completion Notes

