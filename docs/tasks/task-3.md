# Task 3: Runner, logs, password broker, tests

## Description
Serial job runner, per-item log files with 30-day retention, the askpass helper and the in-app password broker (Unix socket, per-run token, peer uid check).

## Context
- Plan: `docs/plans/2026-11-26-bumpbar.md` (approved 2026-11-26)
- Mockup: `docs/mockups/menu.html` (frames 1-9, approved 2026-11-26)
- Decisions: `docs/decisions.md`
- Depends on tasks 1 and 2.

## Acceptance Criteria
- [ ] Serial queue: no check during an update, no second run, double Update ignored
- [ ] Timeouts: hung tool marks only that item/source as error
- [ ] Logs in `~/Library/Logs/Bumpbar/`, one file per item per run, older than 30 days removed
- [ ] `bumpbar-askpass` helper + broker: token and uid checked, refused outside a run, password cached for the run, wiped at end/Stop/quit
- [ ] Wrong password: re-prompt up to 3 tries, then remaining password items Skipped
- [ ] Cancel = Skipped, not Failed; later items not prompted again
- [ ] Interrupted run: unfinished items marked Interrupted on next launch
- [ ] App Store: after `mas update`, re-check `mas outdated` + `mdfind 'kMDItemAppStoreAdamID == <id>'`; still outdated or duplicate copies -> warning with paths, not Done (task 1 finding)
- [ ] App Store network errors (NSURLErrorDomain -1200, "No bag entry") -> "App Store unreachable - check VPN or connection"
- [ ] Installer notes such as "The install requires logging out now." shown on the item (xquartz spike)
- [ ] Timeout kills the whole process group (brew/npm children can keep the output pipes open after the parent is killed); test with a child that holds the pipe
- [ ] Every row of the plan's abuse table has a passing test
- [ ] Opus review of broker and runner, findings fixed

## Testing Checklist
- [ ] `swift test` output recorded
- [ ] Real `sudo -A -k true` twice in one run with the owner typing once; logs scanned for the password

## Handoff
- Done so far:
- Next step:
- Blockers / open questions:

## Commits

## Completion Notes

