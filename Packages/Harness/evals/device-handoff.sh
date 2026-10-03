#!/bin/bash
# Real-model lifecycle acceptance. Start the local relay with EVAL_MODEL/EVAL_BASE_URL/EVAL_API_KEY first.
set -euo pipefail
qa_root=$(cd "$(dirname "$0")/../../.." && pwd)
export TEST_RUNNER_QA_SESSION="$(cat "$qa_root/.superpowers/client-handoff/session")"
exec bash "$qa_root/verification/client-handoff/run-iphone.sh" "${1:?device UDID}" \
  "$qa_root/verification/client-handoff/ClientHandoffQA.swift" "${@:2}"
