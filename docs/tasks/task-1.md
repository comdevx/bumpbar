# Task 1: Spike: askpass without a terminal, mas root path, notifications and login item

## Description
Answer the open questions of plan milestone 1 by real runs on this Mac before any app code is written.

## Context
- Plan: `docs/plans/2026-11-26-bumpbar.md` (approved 2026-11-26)
- Mockup: `docs/mockups/menu.html` (frames 1-9, approved 2026-11-26)
- Decisions: `docs/decisions.md`

## Acceptance Criteria
- [x] `sudo -A -k true` from a process with no tty, with `SUDO_ASKPASS` pointing at a helper, gets the password from the helper (owner types it once)
- [x] Two separate sudo processes in one run: confirm whether the second calls askpass again (decides how often the in-memory cache is used)
- [x] Wrong password: confirm how many times sudo calls askpass before failing and the exit code
- [x] Cancel (helper exits non-zero): confirm sudo's exit code and message
- [x] Homebrew passes `-A` with `SUDO_ASKPASS` set: verified on a real brew command that calls sudo (a pkg cask upgrade if one is outdated; otherwise recorded as not testable now)
- [x] mas: installed with `brew install mas`; `mas outdated --json` output captured as a fixture; how `mas update` gets root without a tty (SUDO_ASKPASS, `sudo -A mas`, or prior `sudo -A -v`)
- [x] A locally built, ad-hoc signed `.app` (LSUIElement) can post a `UNUserNotificationCenter` notification and register with `SMAppService.mainApp`
- [x] Findings written into the plan (Password broker, Sources) and `docs/decisions.md`

## Implementation Notes
- Spike code lives in the scratchpad, not the repo; only findings and fixtures come back.
- Owner must be present for the password steps.

## Testing Checklist
- [ ] Each criterion above backed by a recorded command and its output

## Findings (2026-11-26, recorded runs in the session scratchpad spike-pw/ and spike-app/)
- askpass, no tty: `SUDO_ASKPASS=<helper> sudo -A -k true` exit 0; helper called once with arg `Password:`, parent process is sudo.
- Credentials are cached per parent process without a tty: a second `sudo -A true` from another process (child `sh`) called the helper again; `sudo -A -k <cmd>` does not refresh the cache. Every brew/mas invocation spawns its own sudo, so the in-memory per-run cache (D-004) is required.
- Wrong password: sudo itself calls the helper 3 times in the same sudo process ("Sorry, try again." x2, then "sudo: 3 incorrect password attempts"), exit 1. The broker can detect "wrong" as a repeat request from the same sudo pid.
- Cancel (helper exit 1): helper called once, "sudo: no password was provided", exit 1.
- mas 7.0.0: `mas outdated --json` prints JSON Lines (one object per app; fields adamID, name, version, newVersion, bundleID, ...), stderr may carry a Spotlight indexing warning; fixture saved as scratchpad fixtures/mas-outdated.jsonl. Plain `mas update <id>` ignores SUDO_ASKPASS ("a terminal is required to read the password"), exit 1. `sudo -A mas update <id>` got the password via the helper but failed: `ISErrorDomain Code=3 "No bag entry" ... Could not find key 'buyProduct' in bag.` (mas issue #1361: caused by proxy/VPN there). Owner's own `mas update` in Terminal.app: `NSURLErrorDomain Code=-1200 "A TLS error caused the secure connection to fail."`. ExpressVPN (Lightway, own daemon, not visible in `scutil --nc list`) was connected: routes 0/1 and 128.0/1 via utun4, DNS 212.115.104.0, xp.apple.com timed out. Owner retried with ExpressVPN off: `mas update 1356178125` succeeded (1.23.0 downloaded) -> the failures were the VPN. Side effect: the App Store installer wrote the new version to a NEW folder `/Applications/App.app` (1.23.0) and left `/Applications/Outline.app` (1.22.3); mas warned "Multiple installations ... exist" and `mas outdated` still lists Outline (mas issues #1185/#627: Apple's installer picks the target; duplicates make mas keep re-updating).
- Decision for the app: App Store updates run `sudo -A /opt/homebrew/bin/mas update <adamID>` (askpass proven in run B; the network part proven by the owner's run). After each mas update, re-run `mas outdated` and `mdfind 'kMDItemAppStoreAdamID == <id>'`; if the item is still outdated or more than one copy exists, show the item as a warning with the paths instead of Done. Cleanup by the owner (delete old Outline.app, rename App.app): now one copy, `/Applications/Outline.app` 1.23.0, `mas outdated` empty. A network/TLS error or "No bag entry" shows "App Store unreachable - check VPN or connection".
- Ad-hoc signed app in ~/Applications: `SMAppService.mainApp.register()` -> enabled (no approval needed), `unregister()` -> notRegistered. Notification permission prompt IS presented by usernoted for the ad-hoc app (log: "Presenting ... category permission as alert"); nobody clicked within 20 s / 90 s, so authorization stayed unanswered (status read 1 while the prompt was pending: do not treat 1 at first launch as a final denial). Third run (bundle id com.local.bumpbar-spike3) with the owner clicking Allow: `requestAuthorization granted=true error=nil`, `add() error=nil`, status 2, usernoted log "Presenting ... as banner". Notifications work for the ad-hoc app.
- `sfltool dumpbtm` keeps a stale BumpbarSpike entry after unregister + delete (harmless).

- Homebrew pkg cask, real run (owner suggested testing an installed cask): `SUDO_ASKPASS=<helper> brew upgrade --cask xquartz` with no tty, 2.8.5 -> 2.8.6, exit 0. Brew ran sudo for the pkg uninstall AND the installer, but the helper was called only ONCE (parent /usr/bin/sudo): brew's sudo calls share one parent process, so sudo's per-parent cache covers the rest. => one prompt per brew invocation; the broker cache matters across items. Installer printed "The install requires logging out now." -> surface installer notes like this on the item.
- Non-greedy `brew outdated` hides casks marked `auto_updates` even when the app never updated itself: xquartz (2.8.5 vs 2.8.6), microsoft-auto-update, cloudflare-warp, microsoft-teams, wireshark-app were all behind and not listed.

## Handoff
- Done so far: password criteria 1-4, login item, notifications (delivered after Allow).
- Next step (superseded, done): (b) owner runs `mas update 1356178125` in Terminal.app to tell whether "No bag entry" comes from running mas under sudo or from the App Store account/network; then choose the mas path (sudo -A mas, or a pty). (c) Homebrew -A on a real pkg cask: no pkg cask outdated today (anydesk, jupyterlab-app, neohtop, tiled are app casks; anydesk and jupyterlab-app are stale; anydesk breaks `brew info` with "invalid date or strptime format - '20260607222215'").
- Blockers / open questions: owner input for (b).

## Commits

## Completion Notes

