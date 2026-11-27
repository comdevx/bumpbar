#!/bin/bash
# Builds Bumpbar.app (without installing it) and packs it into dist/Bumpbar-<version>.dmg with a link to
# /Applications for drag-and-drop install, plus a .sha256 checksum file.
# Free distribution: the app is ad-hoc signed and not notarized, so first launch needs
# System Settings > Privacy & Security > "Open Anyway" (see README, Install).
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(sed -nE 's/^public let version = "([^"]+)".*/\1/p' Sources/BumpbarCore/Models.swift)"
[[ -n "$VERSION" ]] || { echo "cannot read version from Sources/BumpbarCore/Models.swift" >&2; exit 1; }

# Release guard (D-012): the app announces the latest GitHub release when it is strictly newer than the running
# version, so a dmg must never reuse a published version or go out with a version that is not newer.
# Numeric component compare in plain bash (no `sort -V`: 0.10.0 must beat 0.9.0). Missing components count as 0.
version_gt() {  # version_gt A B: true when A > B
  local IFS=. i x y
  local -a a b
  a=(${1#[vV]}); b=(${2#[vV]})
  for ((i = 0; i < ${#a[@]} || i < ${#b[@]}; i++)); do
    x=${a[i]:-0}; y=${b[i]:-0}
    [[ "$x" =~ ^[0-9]+$ && "$y" =~ ^[0-9]+$ ]] || return 1
    ((10#$x > 10#$y)) && return 0
    ((10#$x < 10#$y)) && return 1
  done
  return 1
}

release_guard() {
  if ! command -v gh >/dev/null 2>&1 || ! gh auth status >/dev/null 2>&1; then
    echo "warning: gh is missing or not logged in; skipping the release guard (version $VERSION is not checked against GitHub)" >&2
    return 0
  fi
  local err out latest
  if out=$(gh release view -R comdevx/bumpbar "v$VERSION" --json tagName -q .tagName 2>&1); then
    echo "refusing to build: release v$VERSION already exists on GitHub. Bump the version in Sources/BumpbarCore/Models.swift (fix = patch, feature = minor) and run again." >&2
    return 1
  elif [[ "$out" != *"release not found"* ]]; then
    echo "warning: could not look up release v$VERSION ($out); skipping the release guard" >&2
    return 0
  fi
  if ! latest=$(gh release view -R comdevx/bumpbar --json tagName -q .tagName 2>&1); then
    if [[ "$latest" == *"release not found"* ]]; then return 0; fi  # no release yet: any version is newer
    echo "warning: could not look up the latest release ($latest); skipping the newer-than-latest check" >&2
    return 0
  fi
  if ! version_gt "$VERSION" "$latest"; then
    echo "refusing to build: version $VERSION is not newer than the latest release $latest. Bump the version in Sources/BumpbarCore/Models.swift and run again." >&2
    return 1
  fi
  echo "release guard: $VERSION is newer than the latest release $latest"
}

release_guard || exit 1
[[ "${1:-}" == "--check-only" ]] && exit 0

scripts/build-app.sh --no-install

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto .build/app/Bumpbar.app "$STAGE/Bumpbar.app"
ln -s /Applications "$STAGE/Applications"

mkdir -p dist
NAME="Bumpbar-$VERSION.dmg"
rm -f "dist/$NAME" "dist/$NAME.sha256"
hdiutil create -volname "Bumpbar $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "dist/$NAME" >/dev/null
hdiutil verify "dist/$NAME" >/dev/null
(cd dist && shasum -a 256 "$NAME" > "$NAME.sha256")
echo "dmg: $PWD/dist/$NAME"
cat "dist/$NAME.sha256"
