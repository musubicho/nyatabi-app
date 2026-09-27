#!/bin/sh
set -eu
export PATH="/opt/homebrew/bin:/usr/local/bin:${PATH:-}"
cd "$(CDPATH= cd -- "$(dirname "$0")" && pwd)"

reinstall=0
if ! cmp -s package-lock.json node_modules/.musubicho-lock; then
  npm ci --ignore-scripts --no-audit --no-fund
  mkdir -p node_modules
  cp package-lock.json node_modules/.musubicho-lock
  reinstall=1
fi

out="../Packages/AgentSDK/Sources/AgentClient/Resources/agent.js"
if [ "$reinstall" -eq 1 ] || [ ! -f "$out" ] || [ -n "$(find src build.mjs package.json package-lock.json tsconfig.json -type f -newer "$out" -print)" ]; then
  npm run build
fi
