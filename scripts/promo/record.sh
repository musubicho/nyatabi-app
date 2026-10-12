#!/bin/bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
USAGE="usage: scripts/promo/record.sh [--lang en|zh-Hans] <scene-id>|all"
LANGUAGE=en
if [ "${1:-}" = --lang ]; then
  [ $# -ge 2 ] || { echo "$USAGE"; exit 2; }
  LANGUAGE=$2
  shift 2
fi
[ $# -eq 1 ] || { echo "$USAGE"; exit 2; }
case "$LANGUAGE" in
  en) LOCALE=en_US; WORLD=kansai; SUBDIR= ;;
  zh-Hans) LOCALE=zh_SG; WORLD=bangkok; SUBDIR=/zh ;;
  *) echo "unknown language $LANGUAGE; $USAGE"; exit 2 ;;
esac

NAME="Nyatabi Promo"
BUNDLE=dev.innei.musubicho
APP=${PROMO_APP:-$ROOT/DerivedData/Build/Products/Debug-iphonesimulator/Nyatabi.app}
OUT=${PROMO_RECORDINGS:-~/git/innei-repo/nyatabi-promo/recordings}$SUBDIR
ASSETS=${PROMO_ASSETS:-~/git/innei-repo/nyatabi-promo/assets/generated}
RECAP_SCENES=(ep3-recap)
if [ "$WORLD" = bangkok ]; then
  MEDIA=(flight-confirmation-zh.png:flight-confirmation.png bangkok-receipt.jpg:ramen-receipt.jpg electricity-bill-zh.png:electricity-bill.png)
  for n in {1..8}; do MEDIA+=("bangkok-$n.jpg:kyoto-$n.jpg"); done
else
  MEDIA=(flight-confirmation.png ramen-receipt.jpg electricity-bill.png kyoto-{1..8}.jpg)
fi
BASE_ARGS=(-debug-fresh -onboarded YES -footprint.introShown YES -account-signed-out -developer.sandbox YES -developer.enabled '<false/>' -AppleLanguages "($LANGUAGE)" -AppleLocale "$LOCALE" -promo-world "$WORLD")

[ -d "$APP" ] || { echo "no Debug build at $APP; build the Nyatabi scheme for the $NAME simulator first"; exit 1; }
mkdir -p "$OUT"

UDID=$(xcrun simctl list devices | grep -F "    $NAME (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
if [ -z "$UDID" ]; then
  UDID=$(xcrun simctl create "$NAME" com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro com.apple.CoreSimulator.SimRuntime.iOS-27-0)
  echo "created $NAME $UDID"
fi
xcrun simctl bootstatus "$UDID" -b > /dev/null
xcrun simctl ui "$UDID" appearance light
xcrun simctl spawn "$UDID" defaults write -g AppleLanguages -array "$LANGUAGE"
xcrun simctl spawn "$UDID" defaults write -g AppleLocale -string "$LOCALE"
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiBars 3 --cellularBars 4 --batteryState discharging --batteryLevel 100
xcrun simctl install "$UDID" "$APP"
xcrun simctl privacy "$UDID" grant location-always "$BUNDLE" || true
xcrun simctl privacy "$UDID" grant photos "$BUNDLE" || true

CATALOG=$(xcrun simctl launch --console "$UDID" "$BUNDLE" -promo list 2>/dev/null | grep -E $'^[a-z0-9-]+\t[0-9.]+$' || true)
[ -n "$CATALOG" ] || { echo "the app printed no promo scenes; is this a Debug build?"; exit 1; }
if [ "$1" = all ]; then
  SCENES=$(echo "$CATALOG" | cut -f1)
else
  echo "$CATALOG" | cut -f1 | grep -qx -- "$1" || { echo "unknown scene $1; known: $(echo "$CATALOG" | cut -f1 | tr '\n' ' ')"; exit 2; }
  SCENES=$1
fi

now() { python3 -I -c 'import time; print(f"{time.time():.3f}")'; }

sync_video_time() {
  python3 -I - "$1" <<'PY'
import subprocess, sys
video = sys.argv[1]
times = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "frame=pts_time", "-of", "csv=p=0", video],
                       capture_output=True, text=True, check=True).stdout.split()
pixels = subprocess.run(["ffmpeg", "-v", "error", "-i", video, "-fps_mode", "passthrough", "-vf", "crop=iw/2:ih/2,scale=1:1",
                         "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], capture_output=True, check=True).stdout
for index in range(min(len(times), len(pixels) // 3)):
    r, g, b = pixels[index * 3:index * 3 + 3]
    if r > 180 and g < 90 and b > 180:
        print(times[index].strip(","))
        break
PY
}

finish_timeline() {
  python3 -I - "$@" <<'PY'
import json, subprocess, sys
source, target, started, synced, video = sys.argv[1], sys.argv[2], float(sys.argv[3]), sys.argv[4], sys.argv[5]
with open(source) as f:
    timeline = json.load(f)
timeline["recordStartedAt"] = started
if synced:
    timeline["syncVideoTime"] = float(synced)
with open(target, "w") as f:
    json.dump(timeline, f, indent=2, sort_keys=True)
events = timeline["events"]
errors = [e["label"] for e in events if e["kind"] == "mark" and e["label"].startswith("error")]
sync = next((e for e in events if e["kind"] == "mark" and e["label"] == "sync"), None)
if sync is None:
    errors.append("error: no sync mark in the timeline")
if not synced:
    errors.append(f"error: no sync flash found in {video}")
if sync is not None and synced:
    probe = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", video],
                           capture_output=True, text=True)
    length = float(probe.stdout.strip() or 0)
    needed = float(synced) - sync["t"] + timeline["duration"]
    if length + 0.05 < needed:
        errors.append(f"error: the video is {length:.2f}s but the scene ends at {needed:.2f}s")
for error in errors:
    print(error)
print(f"{len(events)} events")
sys.exit(1 if errors else 0)
PY
}

record() {
  local id=$1 duration container timeline video log started synced waited recorder
  duration=$(echo "$CATALOG" | awk -F'\t' -v id="$id" '$1 == id { print $2 }')
  video=$OUT/$id.mp4
  log=$(mktemp -t promo-record)
  xcrun simctl terminate "$UDID" "$BUNDLE" 2> /dev/null || true
  if ! container=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data) || [ -z "$container" ] || [ ! -d "$container" ]; then
    echo "$id: FAILED, simctl found no data container for $BUNDLE"
    rm -f "$log"
    return 1
  fi
  timeline=$container/Documents/promo-timeline.json
  rm -f "$timeline" "${OUT:?}/${id:?}.recap.mp4"
  rm -rf "${container:?}/tmp/recap"
  mkdir -p "$container/Documents/promo" || { echo "$id: FAILED, could not create $container/Documents/promo"; rm -f "$log"; return 1; }
  for entry in "${MEDIA[@]}"; do
    name=${entry%%:*}
    source=$ASSETS/$name
    if [ ! -f "$source" ] && [ -f "$ASSETS/${entry#*:}" ]; then
      source=$ASSETS/${entry#*:}
      echo "$id: no $name yet, standing in ${entry#*:}"
    fi
    if [ ! -f "$source" ]; then
      echo "$id: missing $ASSETS/$name"
    elif ! cp "$source" "$container/Documents/promo/$name"; then
      echo "$id: FAILED, could not stage $name"
      rm -f "$log"
      return 1
    fi
  done

  xcrun simctl io "$UDID" recordVideo --codec h264 --force "$video" > "$log" 2>&1 &
  recorder=$!
  waited=0
  until grep -q "Recording started" "$log"; do
    sleep 0.1
    waited=$((waited + 1))
    if [ $waited -ge 100 ]; then
      echo "$id: FAILED, recordVideo did not start: $(cat "$log")"
      kill "$recorder" 2> /dev/null || true
      rm -f "$log"
      return 1
    fi
  done
  started=$(now)

  if ! xcrun simctl launch "$UDID" "$BUNDLE" -promo "$id" "${BASE_ARGS[@]}" > /dev/null; then
    echo "$id: FAILED, simctl could not launch $BUNDLE"
    kill -INT "$recorder" 2> /dev/null || true
    wait "$recorder" || true
    rm -f "$log"
    return 1
  fi
  sleep "$(python3 -I -c "print($duration + 2)")"
  waited=0
  until [ -f "$timeline" ] || [ $waited -ge 600 ]; do
    sleep 0.5
    waited=$((waited + 1))
  done
  sleep 0.5
  kill -INT "$recorder"
  wait "$recorder" || true
  rm -f "$log"
  xcrun simctl terminate "$UDID" "$BUNDLE" 2> /dev/null || true

  [ -f "$timeline" ] || { echo "$id: FAILED, the app wrote no timeline"; return 1; }
  for rendered in "$container"/tmp/recap/*.mp4; do
    if [ -f "$rendered" ]; then cp "$rendered" "$OUT/$id.recap.mp4"; echo "$id: recap video → $OUT/$id.recap.mp4"; fi
  done
  if printf '%s\n' "${RECAP_SCENES[@]}" | grep -qx -- "$id" && [ ! -f "$OUT/$id.recap.mp4" ]; then
    echo "$id: FAILED, the app rendered no recap video"
    return 1
  fi
  synced=$(sync_video_time "$video")
  if finish_timeline "$timeline" "$OUT/$id.timeline.json" "$started" "$synced" "$video" | sed "s/^/$id: /"; then
    echo "$id: ok → $video (sync flash at ${synced}s)"
  else
    echo "$id: FAILED, see the errors above"
    return 1
  fi
}

echo "simulator $NAME $UDID"
failed=()
for id in $SCENES; do record "$id" || failed+=("$id"); done
[ ${#failed[@]} -eq 0 ] || { echo "failed scenes: ${failed[*]}"; exit 1; }
