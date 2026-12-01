# Decisions

## D-001: Native SwiftUI menu bar app (2026-11-26)
- Decision: SwiftUI `MenuBarExtra` (window style), SwiftPM, macOS 14+.
- Why: owner choice; native look, no host app needed.
- Rejected: SwiftBar/xbar plugin — owner wanted a native app.

## D-002: Personal use only, local git, no remote (2026-11-26) — Superseded by D-010
- Decision: built for this Mac only; not distributed; no GitHub remote; fixed PATH for this Mac.
- Why: owner compared with lu-zhengda/updater, Upto, TopOff, which already cover most of it.
- Rejected: GitHub Releases distribution (needed notarization workarounds, PATH discovery, CI).

## D-003: English only (2026-11-26)
- Decision: UI strings in English, no localization.
- Why: owner choice after first asking for multi-language.

## D-004: Password asked once per run, memory only (2026-11-26)
- Decision: askpass helper + in-app broker; password cached in memory for one run, wiped at end; 3 tries; Cancel = Skipped.
- Why: owner accepted the recommendation; separate brew/mas processes would otherwise prompt per item.
- Rejected: Keychain storage — keeps an admin password at rest; prompting per item — many prompts.

## D-005: Notify only for major npm/pnpm bumps and macOS (2026-11-26) — major part superseded by D-013
- Decision: major = first version component increases; macOS always notify only; "Update all" runs only safe items.
- Why: major bumps and OS updates can break things or need a restart.

## D-006: App Store updates via `sudo -A mas update` (2026-11-26)
- Decision: run `sudo -A /opt/homebrew/bin/mas update <adamID>` with the askpass helper; verify afterwards (outdated + duplicate copies).
- Why: plain `mas update` ignores SUDO_ASKPASS and needs a terminal; under `sudo -A` the helper is used. Spike also showed the App Store installer may write a second copy (`/Applications/App.app` for Outline), so success is checked, not assumed.
- Rejected: pseudo-terminal wrapper around mas — more moving parts, not needed.

## D-007: Keep non-greedy Homebrew check; auto-updating casks are not listed (2026-11-26)
- Decision: keep `brew outdated` without `--greedy`; casks marked `auto_updates` are not shown even if behind.
- Why: owner choice after seeing the data: of 37 greedy results on this Mac, 26 were deleted apps and several had already updated themselves; only flutter (and maybe Android Studio) were really behind.
- Rejected: greedy plus real-version comparison (app Info.plist / pkg receipt) — owner preferred the simple rule; greedy for all — false positives (Cursor, Ghostty, Lens).

## D-008: Accepted risk: sudo runs user-writable Homebrew binaries (2026-11-26)
- Decision: keep `sudo -A /opt/homebrew/bin/mas update` and brew's own sudo calls without checking the target binary's owner/signature.
- Why: `/opt/homebrew` is owned by the user, so a same-user process could swap `mas` (or a downloaded pkg) and gain root when the password is typed. This is inherent to Homebrew itself (plain `brew upgrade` has the same exposure); checking signatures of every installer is out of scope for a personal tool. Found by the Opus review of task 3.
- Rejected: signature checks before sudo — large effort, does not cover brew's own sudo calls.

## D-009: Quit lives in a menu on the gear button (2026-11-26)
- Decision: the popover's gear button opens a small menu: "Settings…" and "Quit Bumpbar".
- Why: the approved mockup had no Quit; owner chose the common menu bar app pattern.
- Rejected: Quit button in the Settings window; right-click on the menu bar icon (hard to discover).

## D-010: Publish the code on GitHub as a public MIT repository (2026-11-27)
- Decision: push to github.com/comdevx/bumpbar, public, MIT license. Still built for the owner's Mac (fixed PATH, ad-hoc signing); no releases or distribution work.
- Why: owner asked to put it on GitHub and make it public.
- Before publishing: history rewritten so commits use the GitHub noreply email instead of the personal address, and `/Users/<name>` paths were replaced with `~` in every commit. Test fixtures and docs captured from this Mac (installed app names) were kept, by owner choice.
- Rejected: keeping the personal email public; dropping docs/ or anonymising fixture app names (more work, owner accepted the app list being visible).

## D-011: Free downloadable dmg on GitHub Releases, not notarized (2026-11-27)
- Decision: `scripts/make-dmg.sh` builds an ad-hoc signed, arm64-only `Bumpbar-<version>.dmg` (+ .sha256) published on GitHub Releases. README explains the one-time "Open Anyway" step. Supersedes the "no releases" part of D-010.
- Why: owner wants others to download and use it without paying for an Apple Developer account.
- Verified: a quarantined copy (simulated browser download) is rejected by Gatekeeper (`spctl` "rejected"); after removing quarantine the app from the dmg launches.
- Rejected: Developer ID signing + notarization ($99/year); Intel/universal build (fixed /opt/homebrew paths, untested).

## D-012: Notify about new Bumpbar versions, do not self-install (2026-11-27)
- Decision: the app checks GitHub Releases with every check and shows a banner with a Download button that opens the release page. Versions follow semantic versioning (`MAJOR.MINOR.PATCH`): fix -> patch, new feature -> minor. The version in `Models.swift` and the release tag `v<version>` must match.
- Why: the app holds the user's sudo password during runs; a self-installing updater would turn a compromised release channel into silent password theft. A notice is small, adds no dependency and executes nothing downloaded.
- Known cost: each manual update of the ad-hoc signed app needs "Open Anyway" again (new quarantined download, different ad-hoc signature).
- Rejected: Sparkle with EdDSA-signed updates (key management, bundle changes; revisit if the app gets real users); no update notice at all.

## D-013: Major npm/pnpm bumps can be updated one at a time (2026-11-29)
- Decision: a major npm/pnpm row gets its own Update button (single-item run) next to a copy-command icon; "Update group" and "Update all" still never run major items. Major rows always sit in a collapsible "N major updates" row (collapsed by default, state remembered), whatever the list length. macOS stays notify only (D-005).
- Why: owner wanted to update majors from the app instead of a terminal; keeping them out of bulk runs still prevents breaking several tools by accident.
- Rejected: majors in "Update all" (bulk breaking changes); keeping majors notify only (owner request).

## D-014: Security fixes are marked, notified and explained (2026-12-01)
- Decision: an update that closes a HIGH or CRITICAL advisory in the installed version (and whose offered version is
  outside the vulnerable range) moves to a "Security fixes" group at the top of the popover with a severity capsule;
  clicking the row expands the advisory details inline (one id per advisory as the link, severity, 2-line summary).
  The existing one-per-check notification leads with security fixes; each advisory id is notified once and obeys
  "Notify when new updates appear". Update rules do not change (D-005, D-013). Always on, no setting.
- Sources (only the installed name + version leave the Mac): npm/pnpm via the npm registry bulk advisory endpoint;
  uv tools via GitHub's advisory database (`/advisories?ecosystem=pip&affects=name@version`, covers ~99.7% of PyPI
  advisories in a 353-advisory sample), with PyPI's per-version `vulnerabilities` list as a cross-check and NVD (by
  CVE id) for the severity of the few advisories GitHub lacks; no severity found = no badge. macOS: only
  security-only releases (Background Security Improvement / Rapid Security Response, version like `26.6.1 (a)`),
  detail = link to Apple's security releases page. Homebrew, App Store, rustup: no data source, not covered.
- Links are built from validated ids (GHSA -> github.com/advisories, CVE -> nvd.nist.gov, PYSEC -> osv.dev, macOS ->
  support.apple.com/en-us/100100); URLs from payloads are never opened.
- Also: the RESTART capsule becomes neutral grey and "Open Software Update" becomes "Software Update" on every macOS row
  (red now means CRITICAL only; the long label wrapped).
- Why: owner request; owner chose sources already contacted (plus NVD for completeness), HIGH/CRITICAL only, macOS kept,
  inline details (a nested popover would take key from the MenuBarExtra window, which re-triggers `popoverOpened`).
- Rejected: OSV.dev (adds Google as a new party); a details window or nested popover; badging every severity; badging
  regular macOS point releases; a setting to turn it off.
