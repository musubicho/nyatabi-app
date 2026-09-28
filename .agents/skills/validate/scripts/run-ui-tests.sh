#!/bin/bash
set -euo pipefail
if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "Usage: $0 DEVICE_UDID TEST.swift [ClassName/testMethod]" >&2
  exit 2
fi
qa_device="$1"
qa_source="$2"
[ -f "$qa_source" ] || { echo "Missing Swift test: $qa_source" >&2; exit 2; }
qa_workspace=$(mktemp -d "${TMPDIR:-/tmp}/musubicho-validate.XXXXXX")
mkdir "$qa_workspace/Tests"
cp "$qa_source" "$qa_workspace/Tests/Validate.swift"
cat > "$qa_workspace/project.yml" <<'YAML'
name: SyncQA
options:
  deploymentTarget:
    iOS: '26.0'
settings:
  base:
    DEVELOPMENT_TEAM: 433DLLA855
    CODE_SIGN_STYLE: Automatic
    GENERATE_INFOPLIST_FILE: YES
    SWIFT_VERSION: '6.0'
targets:
  SyncQA:
    type: bundle.ui-testing
    platform: iOS
    sources: [Tests]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: dev.innei.musubicho.syncqa
        TARGETED_DEVICE_FAMILY: 1
schemes:
  SyncQA:
    build:
      targets:
        SyncQA: all
    test:
      targets: [SyncQA]
YAML
xcodegen generate --spec "$qa_workspace/project.yml"
qa_options=()
if [ "$#" -eq 3 ]; then qa_options+=("-only-testing:SyncQA/$3"); fi
echo "Evidence directory: $qa_workspace"
xcodebuild -project "$qa_workspace/SyncQA.xcodeproj" -scheme SyncQA \
  -destination "platform=iOS,id=$qa_device" -allowProvisioningUpdates \
  -resultBundlePath "$qa_workspace/result.xcresult" "${qa_options[@]}" test \
  > "$qa_workspace/xcodebuild.log" 2>&1 || {
    tail -60 "$qa_workspace/xcodebuild.log"
    exit 1
  }
xcrun xcresulttool get test-results summary --path "$qa_workspace/result.xcresult"
