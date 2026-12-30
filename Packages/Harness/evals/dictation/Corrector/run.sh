#!/bin/sh
# Dictation bench, on-device correction: Apple Foundation Models over <run-dir>/correct-input.json on a physical iPhone.
# Usage: run.sh <iPhone-UDID> <private-run-dir> [input.json] [name]   → <private-run-dir>/<name>.raw.json
#   input defaults to <private-run-dir>/correct-input.json (free correction), name to fm
# Builds a separate probe app (dev.innei.dictationcorrector); the phone needs Apple Intelligence on and must stay
# unlocked while it runs. The input (the user's own text) is bundled from the private dir and never committed.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
udid=$1
run=$2
input=${3:-$run/correct-input.json}
name=${4:-fm}
work=${TMPDIR:-/tmp}/dictation-corrector
mkdir -p "$work" "$here/input"
cp "$input" "$here/input/correct-input.json"
xcodegen generate --spec "$here/project.yml" --quiet
xcodebuild -project "$here/Corrector.xcodeproj" -scheme Corrector -configuration Release \
  -destination "id=$udid" -derivedDataPath "$work/dd" -allowProvisioningUpdates -quiet build
xcrun devicectl device install app --device "$udid" "$work/dd/Build/Products/Release-iphoneos/Corrector.app"
token=$(date +%s)
xcrun devicectl device process launch --device "$udid" --terminate-existing dev.innei.dictationcorrector -- -runId "$token"
i=0
while [ $i -lt 720 ]; do
  sleep 10
  if xcrun devicectl device copy from --device "$udid" --domain-type appDataContainer \
      --domain-identifier dev.innei.dictationcorrector --source Documents/fm-output.json \
      --destination "$work/fm-output.json" >/dev/null 2>&1 \
      && node -e "const r=require(process.argv[1]); if (r.runId !== process.argv[2]) process.exit(1); console.log(r.rows.length + '/' + r.total + ' ' + r.availability); process.exit(r.rows.length === r.total ? 0 : 2)" "$work/fm-output.json" "$token"; then
    node -e "const fs=require('fs'); const r=require(process.argv[1]); fs.writeFileSync(process.argv[2], JSON.stringify(r.rows, null, 1)); fs.writeFileSync(process.argv[3], JSON.stringify({device: r.device, system: r.system, availability: r.availability}, null, 1))" \
      "$work/fm-output.json" "$run/$name.raw.json" "$run/$name.device.json"
    rm -f "$here/input/correct-input.json"
    echo "results: $run/$name.raw.json"
    exit 0
  fi
  i=$((i + 1))
done
echo "no complete results after 2 hours" >&2
exit 1
