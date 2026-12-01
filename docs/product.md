# Bumpbar: product

Job, hero flow and the popover budget are drafted in `docs/tasks/task-15.md` section 1 and wait for the owner's
decisions (task 15). This file records owner decisions on product reviews (jobs-review) so cut ideas do not return.

## Decisions (owner overrides of the reviewer)
- 2026-12-01, security fixes (D-014): only HIGH and CRITICAL advisories get the badge and the notification (the intake
  reviewer proposed all severities). macOS security-only releases are kept (the reviewer proposed dropping macOS).
- 2026-12-01: unknown severity -> look it up (GitHub, then NVD); still unknown -> no badge (reviewer: no badge).
- 2026-12-01: security rows get a leading chevron (frame 16X-C) because the owner found nothing showed the row opens
  details; advisory summaries show in full (no 2-line clamp). Reviewer's proposal to shorten macOS titles to "macOS Tahoe"
  declined: the owner wants a too-long name to scroll instead (mockup `docs/mockups/marquee.html`, approved 2026-12-01:
  scroll on hover over the text column only, 0.6 s delay, small overflow < 40 pt glides once, long names loop Music-style
  at most twice, 16 pt edge fade, never while details are open, Reduce Motion = help tag instead; row names only).

## Not doing
- 2026-12-01: vulnerabilities without an available update (that is `npm audit`, not Bumpbar).
- 2026-12-01: security data for Homebrew, App Store, rustup (no data source).
- 2026-12-01: badges on regular macOS point releases (nearly all carry security content; no signal).
- 2026-12-01: a second notification, a menu bar icon change, a setting, a details window or nested popover,
  "Update group" on the Security fixes group, picking the smallest fixing version instead of the latest.
- 2026-12-01: variants for the security-row cue rejected: trailing chevron after the capsule (reads as "go to another
  screen" and as part of the badge), blue "· N vulnerabilities ›" text in the version line (truncates "major" and versions).
