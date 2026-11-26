# Bumpbar

A menu bar app for this Mac that shows available updates from Homebrew, the App Store, npm and
pnpm globals, rustup, uv tools and macOS, and updates the safe ones from the menu.

## Build and install

Requirements: macOS 14+, Xcode with Swift 6. Optional per source: Homebrew, `mas`, npm, pnpm,
rustup, uv.

```sh
scripts/build-app.sh        # builds, signs ad hoc, installs ~/Applications/Bumpbar.app
open ~/Applications/Bumpbar.app
```

Open at login, the daily check time, notifications and sources are in Settings (gear button →
Settings…). Quit is in the same menu.

## Using it

- The icon shows the number of updates. Click it for the list.
- "Update all" runs every safe item. Major npm/pnpm versions and macOS updates are notify only.
- Items marked "password" need your Mac password. Bumpbar asks once per run and forgets it when
  the run ends.
- "View log" on a failed item opens its log.

## Where things are

- Logs: `~/Library/Logs/Bumpbar/` (kept 30 days)
- Last results and run state: `~/Library/Application Support/Bumpbar/`

## Tests

```sh
~/.claude/bin/heavy-lock run -n build -- swift test
scripts/fidelity.sh
```

More test modes are listed in `CLAUDE.md`.
