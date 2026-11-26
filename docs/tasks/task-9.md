# Task 9: App icon

## Description
Finder/Login Items/notification icon for Bumpbar.

## Acceptance Criteria
- [x] Mockup with 3 options at 128-16 px, light/dark, Dock, Finder, notification (`docs/mockups/icon.html`, `icon.png`); owner chose option A (blue circled down arrow) on 2026-11-27
- [x] `Resources/icon/AppIcon.svg` -> `scripts/make-icon.sh` -> `AppIcon.icns` (16-1024 incl. @2x, alpha)
- [x] `scripts/build-app.sh` copies the icns and sets `CFBundleIconFile`; signature verifies (`codesign --verify --deep --strict`)
- [x] Installed app: `NSWorkspace.iconForFile` returns the new icon (macOS 26 renders it with its glass treatment)

## Handoff
- Done: all criteria.
- Next step: none.
- Blockers / open questions: none.

## Commits

## Completion Notes
No code behaviour changed; `swift test` not affected (build script and resources only).
