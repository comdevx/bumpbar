# Bumpbar

Personal macOS menu bar app that checks Homebrew, App Store (mas), npm/pnpm globals, rustup, uv
tools and macOS for updates and runs the safe ones. Public MIT repo github.com/comdevx/bumpbar
(D-010); free dmg on GitHub Releases (D-011); new-version notice, no self-install (D-012). Plan: `docs/plans/2026-11-26-bumpbar.md`. Decisions and their reasons:
`docs/decisions.md` (never reverse one silently). Tasks: `docs/task.md` + `docs/tasks/`.

## Build and test

Every compile and test goes through the machine queue (`~/.claude/bin/heavy-lock run -n build -- ...`).

| What | Command |
|---|---|
| Unit + render tests | `~/.claude/bin/heavy-lock run -n build -- swift test` |
| Real read-only check commands through the parsers | `BUMPBAR_INTEGRATION=1` + the test command |
| Real sudo, cancel and wrong-password paths only (no password needed) | `BUMPBAR_SUDO_INTEGRATION=1` + `swift test --filter Sudo` |
| Real npm update end to end | `npm install -g ms@2.0.0`, then `BUMPBAR_E2E=1` + the test command, then `npm uninstall -g ms` |
| Mockup fidelity (30 frames, 2 pt tolerance) | `scripts/fidelity.sh [out-dir]` (default `.build/fidelity`) |
| Re-render the app icon after editing `Resources/icon/AppIcon.svg` | `scripts/make-icon.sh` (writes `AppIcon.icns`, committed) |
| Release dmg + checksum in `dist/` (ad hoc signed, not notarized) | pick the version by semver (fix = patch, feature = minor), edit `Models.swift`, `scripts/make-dmg.sh`, then `gh release create v<version> dist/Bumpbar-<version>.dmg dist/Bumpbar-<version>.dmg.sha256` (not `dist/*`: old versions stay in `dist/`) |
| Build, sign ad hoc, install `~/Applications/Bumpbar.app` | `scripts/build-app.sh` (re-execs through heavy-lock, quits the running app first) |

Owner-present checks (need the real Mac password; never run them without the owner):
- `.build/debug/bumpbar-sudo-manual [--brew-cask <token>]`: two sudo items in one run, expect
  exactly 1 prompt and no password in the logs.
- `~/Applications/Bumpbar.app/Contents/MacOS/Bumpbar --qa-password-check`: the real app's password
  panel; report in `~/Library/Application Support/Bumpbar/qa-password-check.txt`.

`Bumpbar --qa-open <settings|settings-hint|log|log-long|log-switch|log-retry|password-preview|password-wrong|popover-state=NAME[>NAME2]>`
opens that window or popover state with fixture content (NAME: list, long, many, updating, finished, empty,
filter, more, selfupdate, major, major-open, checking, checking-slow, security, security-open (details open on the critical row), security-macos, security-many (37 updates, banner, filter), security-run / security-failed / security-after (frames 16L-1/2/3: a run on the security list, serve failed, the list afterwards; `next` stays with a disabled Update during a run); long-names (every tag kind with names too long for 360 pt: truncation, no overlap); the second state replaces the first after 12 s; `log-retry` steps through frame 12
every 6 s: old attempt, running, done with "Previous attempt", blocked; the password panels follow the system
appearance, check them in light and dark). Read the real frames with System Events
(`{name, position, size} of every window`); never touches sudo or real data. Quit the running app first.

`BUMPBAR_DEMO_ITEMS=N` launches the app with N made-up npm items and no checks. QA and demo
launches never write `last-results.json` and never make the GitHub release request (no fetcher is wired,
tested in `ReleaseLookupWiringTests`). `popover-state=selfupdate` fakes running 0.1.0 and release 0.2.0.

Version line (frame 11C): every popover shows `Bumpbar <version>` under the header (with a green check and "latest version" after a successful lookup), replaced by the banner when a newer release is shown.

New-version notice (D-012): every check (scheduled and manual) makes one GET to
`https://api.github.com/repos/comdevx/bumpbar/releases/latest`; only `https://github.com/comdevx/bumpbar/releases/...`
page URLs are ever opened. `scripts/make-dmg.sh` refuses (before building) a version that already has a
release or is not newer than the latest one (`--check-only` runs just that guard; skipped with a warning
when `gh` is missing or the lookup fails).

## Rules that are easy to break

- Never run real updates from tests or experiments except the npm `ms` e2e above. Tests use stub
  runners or harmless commands.
- Homebrew: never `--greedy` (D-007), drop stale casks (app or pkg receipt gone), query cask info
  one token per call (one untrusted-tap cask breaks a multi-token call).
- Major npm/pnpm bumps (D-013, supersedes the major part of D-005) are updated one at a time from their own row:
  `RunPlanner.plan` lets a major item run only as the single item of a run; "Update group" / "Update all" never run
  majors. Every macOS item is notify only and never runs (D-005). Majors always sit in the collapsed
  "N major updates" row at the top of their group (open state persisted in `expandedMajorGroups`).
- Opening the popover with results older than 1 h (or never, or dated in the future) starts one check
  (`AppModel.popoverOpened`, fed by `WindowFitter.onShow` = the window becoming key, which fires on every open; the
  SwiftUI `onAppear` does not). QA and demo launches switch it off (`autoCheckOnOpen`). Debug line:
  `log stream --level debug --predicate 'subsystem == "com.local.bumpbar"'`. The subtitle shows
  "Checking <source>… · i of n" (+ " · N s" after 10 s on one source).
- Security fixes (D-014): rows whose update closes a HIGH/CRITICAL advisory (or a macOS security-only release) leave their
  source group for the "Security fixes" group at the top (`AppModel.buildGroups`; never collapsed, no group action, no "Show N
  more", not in "N major updates"). "Update group" of a source group runs only the rows still shown in it (moved security rows run via their own Update or "Update all"). The capsule takes the single badge slot (replaces MAJOR/RESTART). The whole row toggles the
  inline details (`openDetailsID`, one at a time, not persisted; closed by `popoverClosed` = `WindowFitter.onHide`, by a run
  start and when the row leaves the results). Advisory links are `SecurityAdvisory.url` (validated id), opened through
  `SystemActions.openURL`, never a payload URL. The HIGH capsule uses its own dark orange token (`Theme.highInk`).
- Commands are argv arrays, never a shell; package names pass `NameValidator` first.
- Password (D-004): kept only in the broker's single mlocked buffer for one run, zeroed in place,
  never logged or persisted. `SUDO_ASKPASS` is a per-run symlink in a 0700 dir; do NOT add env vars
  for the helper (Homebrew's `bin/brew` re-execs with `env -i` and drops them). The broker trusts a
  request only after kernel checks: peer is our helper binary, its parent is `/usr/bin/sudo`, that
  sudo descends from the runner's current child and is in its process group, and a password item is
  running. Group membership alone is not enough (a same-user process can `setpgid` into it).
- App Store updates run `sudo -A /opt/homebrew/bin/mas update <adamID>` (plain mas ignores
  SUDO_ASKPASS) and are verified afterwards: still outdated or duplicate copies -> Warning (D-006).
  A VPN breaks App Store downloads ("No bag entry", TLS -1200).
- Timeouts of password items: SIGTERM to sudo, never SIGKILL a root group; if pipes stay open the
  item is a Warning and later password items are skipped.
- UI changes need an approved mockup in `docs/mockups/` first; specs in `docs/mockups/spec/`; the
  fidelity gate must stay at 0 FAIL. UI strings are English only (D-003).
- The MenuBarExtra window sizes itself from the first layout pass and does not shrink afterwards:
  never measure-then-switch layouts in the popover; size scroll areas in one pass
  (`frame(maxHeight:)` + `fixedSize(vertical)`, see task 7). Off-screen tests cannot show the
  window bug; check the real window frame via Accessibility. The window also never shrinks by itself:
  `PopoverRoot` and the password panel attach `WindowFitter` (task 8); keep it on any new hosted window.
- This Mac's calendar is Buddhist: tests that format dates must set a Gregorian calendar.
- Notification authorization reads "denied" while the first permission prompt is still pending;
  do not treat it as final at first launch.

## Where things live

- Logs: `~/Library/Logs/Bumpbar/` (one file per item per run, 30 days).
- State: `~/Library/Application Support/Bumpbar/` (`last-results.json`, `run-state.json`).
- Settings: UserDefaults domain `com.local.bumpbar`.
