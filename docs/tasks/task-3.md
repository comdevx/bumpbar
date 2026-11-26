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
- [x] Every row of the plan's abuse table has a passing test
- [x] Opus review of broker and runner, findings fixed

## Testing Checklist
- [x] `swift test` output recorded
- [x] Real `sudo -A -k true` twice in one run with the owner typing once; logs scanned for the password

## Owner-present runs
- 2026-11-26 17:3x, commit cf3d5ed + absolute-helper-path fix: `.build/debug/bumpbar-sudo-manual` -> both `sudo -A -k /usr/bin/true` items done, password prompts shown: 1, password found in logs: no, broker wiped: true, no sudo creds left afterwards. Must be re-run after the review fixes (peer verification changes the request path).

- 2026-11-26 18:06, commit with ancestry fix + --brew-cask mode: `.build/debug/bumpbar-sudo-manual --brew-cask xquartz` -> real `brew reinstall --cask xquartz` (brew spawned sudo for pkg uninstall + installer) done, `sudo -A -k /usr/bin/true` done, password prompts shown: 1, password found in logs: no, broker wiped: true, no sudo creds left; item note "installer: The install requires logging out now." captured. Proves the brew-spawned sudo passes the ancestry/pgid checks.

## Reviews
- Opus review 1: 8 findings (token-only trust, CoW wipe, wrong too-many-wrong, stale prompt, client pid, sudo timeout, mas trust, Stop/wipe/cap) -> all fixed except mas/Homebrew trust (accepted, D-008), commit 2f557d1.
- Opus review 2: process-group join bypass (critical) -> ancestry check + real-sudo attack regression test (red then green); prompter-independent cancellation; helper signal-window comment. Commit 1563e3d.

## Handoff
- Done: all criteria; the abuse-table row "second app instance" moves to task 5 (single-instance is app-level).
- Next step: task 4.
- Blockers / open questions: none.

## Commits
- cf3d5ed runner, broker, helper, logs, run-state
- 2f557d1 hardening after review 1
- 1563e3d ancestry check after review 2
- (next) manual --brew-cask mode

## Completion Notes
Verified 2026-11-26: `swift test` 178 passed; `BUMPBAR_SUDO_INTEGRATION=1 swift test --filter Sudo` 15 passed; owner-present runs above. API for task 4: PasswordPrompter returns [UInt8]? and has dismissPrompt(); endItem needs stderr; no BUMPBAR_ASKPASS_* env (link-based SUDO_ASKPASS). Remaining items: second-instance guard (task 5).

