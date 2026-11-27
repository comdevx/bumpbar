#!/bin/bash
# Builds Bumpbar.app (without installing it) and packs it into dist/Bumpbar-<version>.dmg with a link to
# /Applications for drag-and-drop install, plus a .sha256 checksum file.
# Free distribution: the app is ad-hoc signed and not notarized, so first launch needs
# System Settings > Privacy & Security > "Open Anyway" (see README, Install).
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(sed -nE 's/^public let version = "([^"]+)".*/\1/p' Sources/BumpbarCore/Models.swift)"
[[ -n "$VERSION" ]] || { echo "cannot read version from Sources/BumpbarCore/Models.swift" >&2; exit 1; }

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
