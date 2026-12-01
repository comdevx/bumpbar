# Bumpbar

A macOS menu bar app that shows available updates from Homebrew, the App Store, npm and pnpm
globals, rustup, uv tools and macOS, and updates the safe ones from the menu.

Built as a personal tool for one Apple Silicon Mac: it assumes Homebrew in `/opt/homebrew`, uses a
fixed PATH, and is signed ad hoc (no notarization). It is shared as-is under the MIT license; expect
to adjust paths for other setups.

## Install (download)

Requirements: a Mac with Apple Silicon (M1 or later), macOS 14 or later. Intel Macs are not supported.

1. Download `Bumpbar-<version>.dmg` from the
   [latest release](https://github.com/comdevx/bumpbar/releases/latest).
2. Open the dmg and drag **Bumpbar** onto **Applications**.
3. Open Bumpbar. macOS says it cannot verify the app, because Bumpbar is free and not notarized by
   Apple (no paid developer account). Click **Done**, then open **System Settings → Privacy &
   Security**, scroll down and click **Open Anyway** next to Bumpbar, and confirm. This is needed once.

   Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/Bumpbar.app`

4. Allow notifications when asked. Open at login, the daily check time and the sources are in
   Settings (gear button → Settings…).

Optional per source: [Homebrew](https://brew.sh) in `/opt/homebrew`, `mas` for the App Store
(`brew install mas`, and be signed in to the App Store), npm, pnpm, rustup, uv. A source whose tool is
missing is simply hidden. Updates marked "password" need an administrator account.

New versions: with every check Bumpbar asks GitHub (one request, nothing about you is sent) whether a
newer release exists and, if so, shows a banner with a **Download** button that opens the release page in
your browser. The popover always shows the running version under the header, with a check mark when it is the latest. It never downloads or installs anything itself. Installing the new version needs **Open
Anyway** again (or the `xattr` command above), because each download is quarantined and ad hoc signed.

Checksum: each release has a `.sha256` file; verify with `shasum -a 256 -c Bumpbar-<version>.dmg.sha256`.

To uninstall: quit Bumpbar (gear button → Quit Bumpbar), delete `/Applications/Bumpbar.app`, and
optionally `~/Library/Logs/Bumpbar` and `~/Library/Application Support/Bumpbar`.

## Build from source

Requirements: Apple Silicon Mac, macOS 14+, Xcode with Swift 6.

```sh
git clone https://github.com/comdevx/bumpbar.git && cd bumpbar
scripts/build-app.sh        # builds, signs ad hoc, installs ~/Applications/Bumpbar.app
scripts/make-dmg.sh         # or: build dist/Bumpbar-<version>.dmg + .sha256
```

## Using it

- The icon shows the number of updates. Click it for the list.
- "Update all" runs every safe item. Major npm/pnpm versions sit in a collapsed "major updates" row and are updated one at a time with their own Update button (or copy the command); macOS updates are notify only.
- Items marked "password" need your Mac password. Bumpbar asks once per run and forgets it when
  the run ends.
- "View log" on a failed item opens its log.
- Updates that fix a known HIGH or CRITICAL vulnerability in the installed version (npm/pnpm and uv tools), and
  security-only macOS releases, move to a "Security fixes" group at the top and lead the notification. Click the row
  for the advisories; each id opens the advisory page. To look them up, Bumpbar sends each package's name and installed
  version to the npm registry, GitHub and PyPI (and NVD when GitHub has no severity).

## Where things are

- Logs: `~/Library/Logs/Bumpbar/` (kept 30 days)
- Last results and run state: `~/Library/Application Support/Bumpbar/`

## Tests

```sh
swift test
```

More test modes are listed in `CLAUDE.md`.

## License

MIT, see `LICENSE`.
