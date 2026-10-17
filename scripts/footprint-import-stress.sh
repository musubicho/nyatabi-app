#!/bin/zsh
# Imports large footprint files into the Debug app on a throwaway simulator and samples memory and the Import row's progress text every second.
# Usage: scripts/footprint-import-stress.sh <file.gpx|file.json>...   (make files with scripts/make-footprint-fixture.py)
# Needs a Debug build at DerivedData/Build/Products/Debug-iphonesimulator/Nyatabi.app and sim-use. Each file gets a fresh install with the sample dataset.
# Memory is the host process RSS. The simulator has no jetsam limit, so a run that passes here can still be killed on a device; use it for timing and trends.
# Logs (seconds, RSS KB, progress text) and a summary land in .superpowers/footprint-stress/<timestamp>/. STRESS_UDID=<udid> reuses a simulator instead of creating one.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ $# -gt 0 ] || { echo "usage: scripts/footprint-import-stress.sh <file>..."; exit 2; }
APP=$ROOT/DerivedData/Build/Products/Debug-iphonesimulator/Nyatabi.app
BUNDLE=dev.innei.musubicho
[ -d "$APP" ] || { echo "missing Debug build at $APP"; exit 1; }
OUT=$ROOT/.superpowers/footprint-stress/$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT"
UDID=${STRESS_UDID:-}
CREATED=0
if [ -z "$UDID" ]; then
  RUNTIME=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if x["isAvailable"] and x["platform"]=="iOS"]; print(r[-1]["identifier"])')
  UDID=$(xcrun simctl create "Nyatabi Import Stress" com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro "$RUNTIME") || exit 1
  CREATED=1
fi
cleanup() { [ $CREATED = 1 ] && { xcrun simctl shutdown "$UDID" 2>/dev/null; xcrun simctl delete "$UDID"; }; }
trap cleanup EXIT
xcrun simctl boot "$UDID" 2>/dev/null
xcrun simctl bootstatus "$UDID" -b >/dev/null

for FILE in "$@"; do
  NAME=$(basename "$FILE")
  LOG=$OUT/$NAME.log
  xcrun simctl terminate "$UDID" $BUNDLE 2>/dev/null
  xcrun simctl uninstall "$UDID" $BUNDLE 2>/dev/null
  xcrun simctl install "$UDID" "$APP"
  CONTAINER=$(xcrun simctl get_app_container "$UDID" $BUNDLE data)
  mkdir -p "$CONTAINER/Library/Application Support"
  cp "$FILE" "$CONTAINER/Library/Application Support/stress-$NAME"
  xcrun simctl launch "$UDID" $BUNDLE -developer.sandbox YES -debug-open "import-footprint:stress-$NAME" >/dev/null
  sleep 3
  # Progress text is read from the Import row: close the import sheet, then scroll the row into view (describe-ui only reports visible rows).
  sim-use tap --device "$UDID" --id footprint-import-close >/dev/null 2>&1
  sleep 1
  sim-use swipe --device "$UDID" --from 200,700 --to 200,200 >/dev/null 2>&1
  PID=$(pgrep -f "Devices/$UDID/.*Nyatabi.app/Nyatabi -developer" | head -1)
  START=$(date +%s)
  : > "$LOG"
  while kill -0 "$PID" 2>/dev/null; do
    NOW=$(( $(date +%s) - START ))
    RSS=$(ps -o rss= -p "$PID" | tr -d ' ')
    TEXT=""
    if (( NOW % 5 == 0 )); then
      TEXT=$(sim-use describe-ui --device "$UDID" 2>/dev/null | grep -oE "Reading the file…( [0-9]+%)?|Saving points… [0-9]+%|Sorting days… [0-9]+%|Import finished|Couldn.t import" | head -1)
    fi
    echo "$NOW $RSS $TEXT" >> "$LOG"
    [[ "$TEXT" == "Import finished" || "$TEXT" == Couldn* ]] && break
    (( NOW > 1800 )) && { echo "timeout" >> "$LOG"; break; }
    sleep 1
  done
  kill -0 "$PID" 2>/dev/null || echo "process exited" >> "$LOG"
  {
    echo "== $NAME ($(du -h "$FILE" | cut -f1))"
    awk '{ if ($2 > peak) peak = $2 } END { printf "peak RSS %d MB, %d s\n", peak / 1024, $1 }' "$LOG"
    awk 'NF > 2 { text = $3; for (i = 4; i <= NF; i++) text = text " " $i; if (text != last) { print $1 " s  " text; last = text } }' "$LOG" | grep -vE "… [1-9][0-9]?%"
  } | tee -a "$OUT/summary.txt"
done
echo "logs: $OUT"
