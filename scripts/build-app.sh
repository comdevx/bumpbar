#!/bin/bash
# Builds Bumpbar.app (release), ad-hoc signs it and installs it to ~/Applications/Bumpbar.app.
# Usage: scripts/build-app.sh [--no-install]
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"

# On the author's Mac heavy builds go through a shared queue (heavy-lock). Re-exec once when that tool
# exists; on any other Mac build directly. Override the path with HEAVY_LOCK=... (empty disables).
HEAVY_LOCK="${HEAVY_LOCK-$HOME/.claude/bin/heavy-lock}"
if [[ -n "$HEAVY_LOCK" && -x "$HEAVY_LOCK" && " ${HEAVY_LOCK_HELD:-} " != *" build "* ]]; then
  exec "$HEAVY_LOCK" run -n build -- "$ROOT/scripts/build-app.sh" "$@"
fi

INSTALL=1
[[ "${1:-}" == "--no-install" ]] && INSTALL=0

BUNDLE_ID="com.local.bumpbar"
VERSION="$(sed -nE 's/^public let version = "([^"]+)".*/\1/p' Sources/BumpbarCore/Models.swift)"
[[ -n "$VERSION" ]] || { echo "cannot read version from Sources/BumpbarCore/Models.swift" >&2; exit 1; }

swift build -c release
BIN="$(swift build -c release --show-bin-path)"

OUT="$ROOT/.build/app"
APP="$OUT/Bumpbar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Bumpbar" "$APP/Contents/MacOS/Bumpbar"
cp "$BIN/bumpbar-askpass" "$APP/Contents/MacOS/bumpbar-askpass"
cp Resources/icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>Bumpbar</string>
  <key>CFBundleDisplayName</key><string>Bumpbar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>Bumpbar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep -s - "$APP"
codesign --verify --deep --strict "$APP"
echo "built: $APP"

if [[ $INSTALL -eq 1 ]]; then
  DEST="$HOME/Applications/Bumpbar.app"
  if pgrep -f "$DEST/Contents/MacOS/Bumpbar" >/dev/null 2>&1 || pgrep -x Bumpbar >/dev/null 2>&1; then
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    for _ in $(seq 1 20); do pgrep -x Bumpbar >/dev/null 2>&1 || break; sleep 0.5; done
    if pgrep -x Bumpbar >/dev/null 2>&1; then
      pkill -TERM -x Bumpbar || true   # clean terminate (the app handles SIGTERM); never SIGKILL
      for _ in $(seq 1 20); do pgrep -x Bumpbar >/dev/null 2>&1 || break; sleep 0.5; done
    fi
    pgrep -x Bumpbar >/dev/null 2>&1 && { echo "Bumpbar is still running; quit it and retry" >&2; exit 1; }
  fi
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  codesign --verify --deep --strict "$DEST"
  echo "installed: $DEST"
fi
