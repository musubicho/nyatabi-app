#!/bin/bash
# Start the QA relay with EVAL_MODEL/EVAL_BASE_URL/EVAL_API_KEY and Sandbox credentials first.
set -euo pipefail
qa_root=$(cd "$(dirname "$0")/../../.." && pwd)
exec bash "$qa_root/Packages/Harness/evals/device-handoff.sh" "${1:?device UDID}" \
  ClientHandoffQA/testSandboxPushOpensColdAndBackgroundAppAndResumesSameRun
