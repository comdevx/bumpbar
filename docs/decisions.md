# Decisions

## D-001: Native SwiftUI menu bar app (2026-11-26)
- Decision: SwiftUI `MenuBarExtra` (window style), SwiftPM, macOS 14+.
- Why: owner choice; native look, no host app needed.
- Rejected: SwiftBar/xbar plugin — owner wanted a native app.

## D-002: Personal use only, local git, no remote (2026-11-26)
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

## D-005: Notify only for major npm/pnpm bumps and macOS (2026-11-26)
- Decision: major = first version component increases; macOS always notify only; "Update all" runs only safe items.
- Why: major bumps and OS updates can break things or need a restart.
