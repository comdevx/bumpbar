#!/bin/bash
# Renders Resources/icon/AppIcon.svg to Resources/icon/AppIcon.icns (all macOS iconset sizes).
# Needs Google Chrome (headless, muted) and the system tools sips + iconutil. Run after editing the SVG.
set -euo pipefail
cd "$(dirname "$0")/.."
SVG="$PWD/Resources/icon/AppIcon.svg"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
printf '<!doctype html><meta charset="utf-8"><style>html,body{margin:0;background:transparent}img{display:block;width:1024px;height:1024px}</style><img src="file://%s">' "$SVG" > "$WORK/page.html"
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --mute-audio --disable-gpu \
  --hide-scrollbars --force-device-scale-factor=1 --default-background-color=00000000 \
  --allow-file-access-from-files --window-size=1024,1024 --screenshot="$WORK/1024.png" "file://$WORK/page.html" >/dev/null 2>&1
mkdir "$WORK/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$WORK/1024.png" --out "$WORK/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d "$WORK/1024.png" --out "$WORK/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$WORK/AppIcon.iconset" -o Resources/icon/AppIcon.icns
cp "$WORK/1024.png" Resources/icon/AppIcon-1024.png
echo "wrote Resources/icon/AppIcon.icns"
