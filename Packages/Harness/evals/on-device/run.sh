#!/bin/sh
# On-device eval probe: quick entry, share intent, outdoor plans and receipt OCR with Apple's on-device model.
# Usage: run.sh <physical-iPhone-UDID> <results-dir> [suites, comma separated; default all]
# Builds a separate app (dev.innei.ondeviceprobe), so the installed Nyatabi and its data are untouched.
# The phone needs Apple Intelligence on and must stay unlocked while it runs.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
udid=$1
out=$2
suites=${3:-quick-entry,quick-entry-holdout,share-intent,outdoor,receipt}
work=${TMPDIR:-/tmp}/on-device-probe
mkdir -p "$work" "$out"
node "$here/make-cases.ts" >/dev/null
xcodegen generate --spec "$here/project.yml" --quiet
xcodebuild -project "$here/OnDeviceProbe.xcodeproj" -scheme OnDeviceProbe -configuration Release \
  -destination "id=$udid" -derivedDataPath "$work/dd" -allowProvisioningUpdates -quiet build
xcrun devicectl device install app --device "$udid" "$work/dd/Build/Products/Release-iphoneos/OnDeviceProbe.app"
token=$(date +%s)
xcrun devicectl device process launch --device "$udid" --terminate-existing dev.innei.ondeviceprobe -- -runId "$token" -suites "$suites"
i=0
while [ $i -lt 240 ]; do
  sleep 5
  if xcrun devicectl device copy from --device "$udid" --domain-type appDataContainer \
      --domain-identifier dev.innei.ondeviceprobe --source Documents/on-device-results.json \
      --destination "$out/raw.json" >/dev/null 2>&1 && grep -q "\"runId\" : \"$token\"" "$out/raw.json"; then
    echo "results: $out/raw.json"
    exit 0
  fi
  i=$((i + 1))
done
rm -f "$out/raw.json"
echo "no results from this run after 20 minutes" >&2
exit 1
