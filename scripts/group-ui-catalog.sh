#!/bin/bash
# Screenshots every group chat UI acceptance scenario (Developer › Catalog › Group Chat UI Acceptance (DebugGroupChatAcceptance.swift)) on one simulator.
# Usage: scripts/group-ui-catalog.sh [scenario...]   e.g. scripts/group-ui-catalog.sh thread pending
# Each scenario launches the Debug build in the sample dataset with -debug-open group-ui:<scenario>, then captures the
# opening frame and the top of the conversation. Output: $OUT/<appearance>/<scenario>.png and <scenario>-top.png, plus index.html.
# Env: UDID (default: main iPhone 18 Pro), APPEARANCE=light|dark|both (default light), OUT (default .superpowers/group-ui/<time>),
# SKIP_BUILD=1 reuses the last build in DerivedData. Refuses a simulator another run has locked (/tmp/musubicho-sim-e2e.<udid>.lock).
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
UDID=${UDID:-2A11521C-A47C-4442-81A6-7C86F87B1E99}
APPEARANCE=${APPEARANCE:-light}
OUT=${OUT:-$ROOT/.superpowers/group-ui/$(date +%Y%m%d-%H%M%S)}
BUNDLE=dev.innei.musubicho
ALL=(thread history empty offline pending photos location musubi cards reply edit mention ended left)
SCENARIOS=("$@")
[ ${#SCENARIOS[@]} -gt 0 ] || SCENARIOS=("${ALL[@]}")

MAIN=2A11521C-A47C-4442-81A6-7C86F87B1E99
LOCKS=("/tmp/musubicho-sim-e2e.$UDID.lock")
[ "$UDID" = "$MAIN" ] && LOCKS+=(/tmp/musubicho-sim-e2e.lock)
for lock in "${LOCKS[@]}"; do
  [ -e "$lock" ] && { echo "simulator $UDID is locked by another run ($lock); pick another with UDID=..."; exit 1; }
done

APP=$ROOT/DerivedData/Build/Products/Debug-iphonesimulator/Nyatabi.app
if [ -z "${SKIP_BUILD:-}" ]; then
  (cd "$ROOT" && xcodegen generate >/dev/null) || { echo "xcodegen failed"; exit 1; }
  mkdir -p "$ROOT/Nyatabi.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
  cp "$ROOT/Package.resolved" "$ROOT/Nyatabi.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
  xcodebuild -project "$ROOT/Nyatabi.xcodeproj" -scheme Nyatabi -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$ROOT/DerivedData" \
    -onlyUsePackageVersionsFromResolvedFile -clonedSourcePackagesDirPath "$HOME/Library/Caches/musubicho/SourcePackages" \
    COMPILATION_CACHE_ENABLE_CACHING=YES COMPILATION_CACHE_CAS_PATH="$HOME/Library/Caches/musubicho/CompilationCache" build 2>&1 \
    | grep -E "error:|BUILD (SUCCEEDED|FAILED)" | sort -u
  [ "${PIPESTATUS[0]}" -eq 0 ] || exit 1
fi
[ -d "$APP" ] || { echo "no build at $APP"; exit 1; }

xcrun simctl boot "$UDID" 2>/dev/null; xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null
xcrun simctl install "$UDID" "$APP" || exit 1

case $APPEARANCE in both) LOOKS=(light dark) ;; *) LOOKS=("$APPEARANCE") ;; esac
for look in "${LOOKS[@]}"; do
  mkdir -p "$OUT/$look"
  xcrun simctl ui "$UDID" appearance "$look"
  for scenario in "${SCENARIOS[@]}"; do
    xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null
    xcrun simctl launch "$UDID" "$BUNDLE" -developer.sandbox YES -footprint.introShown YES -debug-open "group-ui:$scenario" >/dev/null
    sleep 7
    xcrun simctl io "$UDID" screenshot "$OUT/$look/$scenario.png" 2>/dev/null
    sim-use swipe --device "$UDID" --from 200,260 --to 200,820 >/dev/null 2>&1
    sim-use swipe --device "$UDID" --from 200,260 --to 200,820 >/dev/null 2>&1
    sleep 1.5
    xcrun simctl io "$UDID" screenshot "$OUT/$look/$scenario-top.png" 2>/dev/null
    echo "$look/$scenario"
  done
done
xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null
xcrun simctl ui "$UDID" appearance light

{
  echo '<!doctype html><meta charset="utf-8"><title>Group chat UI acceptance</title>'
  echo '<style>body{font:14px -apple-system,sans-serif;background:#F7F1EA;margin:24px}h2{margin:32px 0 8px}figure{display:inline-block;margin:0 16px 16px 0}img{width:300px;border-radius:24px;box-shadow:0 2px 12px #0002}figcaption{color:#6F6861;margin-top:6px}</style>'
  for look in "${LOOKS[@]}"; do
    for scenario in "${SCENARIOS[@]}"; do
      echo "<h2>$scenario · $look</h2>"
      for shot in "$scenario" "$scenario-top"; do
        echo "<figure><img src=\"$look/$shot.png\" alt=\"$shot\"><figcaption>$shot</figcaption></figure>"
      done
    done
  done
} > "$OUT/index.html"
echo "screenshots: $OUT/index.html"
