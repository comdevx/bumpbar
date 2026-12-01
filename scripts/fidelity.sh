#!/bin/bash
# Renders the 30 mockup frames (swift test), then composes mockup|live images and a summary table.
# Usage: scripts/fidelity.sh [output-dir]   (default: .build/fidelity)
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-$PWD/.build/fidelity}"
export BUMPBAR_FIDELITY_OUT="$OUT"
mkdir -p "$OUT"
HEAVY_LOCK="${HEAVY_LOCK-$HOME/.claude/bin/heavy-lock}"
if [[ -n "$HEAVY_LOCK" && -x "$HEAVY_LOCK" ]]; then
  "$HEAVY_LOCK" run -n build -- swift test --filter BumpbarUITests.FidelityTests
else
  swift test --filter BumpbarUITests.FidelityTests
fi
export NODE_PATH="$(npm root -g)"
COMPOSER="$HOME/.claude/skills/mockup-design/scripts/compose-side-by-side.cjs"
SUMMARY="$OUT/summary.md"
printf '# Fidelity summary\n\n| frame | keys PASS | keys FAIL | total |\n|---|---|---|---|\n' > "$SUMMARY"
for f in populated dark updating empty settings log icons password password-dark password-dark-wrong retry-running retry-done retry-blocked many selfupdate major-collapsed major-expanded checking-fast checking-slow copied-row security-light security-dark security-inline security-inline-dark security-macos-both security-inline-macos security-six security-pileup security-pileup-dark security-run; do
  node "$COMPOSER" "$OUT/menu-$f/mockup.png" "$OUT/menu-$f/live.png" "$OUT/menu-$f/side-by-side.png" --labels "Mockup,Live" >/dev/null
  line=$(grep -m1 '^Keys:' "$OUT/menu-$f/diff.md")
  pass=$(echo "$line" | sed -E 's/Keys: ([0-9]+) PASS.*/\1/'); fail=$(echo "$line" | sed -E 's/.*\/ ([0-9]+) FAIL.*/\1/'); tot=$(echo "$line" | sed -E 's/.*of ([0-9]+)/\1/')
  echo "| menu-$f | $pass | $fail | $tot |" >> "$SUMMARY"
done
cat "$SUMMARY"
