#!/bin/sh
# On-device category eval (Foundation Models vs the app's keyword match).
# Usage: run.sh <physical-iPhone-UDID> <results-dir>
# Builds a separate probe app (dev.innei.categoryprobe) so the installed Nyatabi and its data are untouched.
# The phone needs Apple Intelligence on and must be unlocked while it runs.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
udid=$1
out=$2
work=${TMPDIR:-/tmp}/category-probe
mkdir -p "$work" "$out"
xcodegen generate --spec "$here/project.yml" --quiet
xcodebuild -project "$here/CategoryProbe.xcodeproj" -scheme CategoryProbe -configuration Release \
  -destination "id=$udid" -derivedDataPath "$work/dd" -allowProvisioningUpdates -quiet build
xcrun devicectl device install app --device "$udid" "$work/dd/Build/Products/Release-iphoneos/CategoryProbe.app"
token=$(date +%s)
xcrun devicectl device process launch --device "$udid" --terminate-existing dev.innei.categoryprobe -- -runId "$token"
i=0
while [ $i -lt 180 ]; do
  sleep 5
  if xcrun devicectl device copy from --device "$udid" --domain-type appDataContainer \
      --domain-identifier dev.innei.categoryprobe --source Documents/category-results.json \
      --destination "$out/raw.json" >/dev/null 2>&1 && grep -q "\"runId\" : \"$token\"" "$out/raw.json"; then
    echo "results: $out/raw.json"
    exit 0
  fi
  i=$((i + 1))
done
rm -f "$out/raw.json"
echo "no results from this run after 15 minutes" >&2
exit 1
