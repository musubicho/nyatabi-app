#!/bin/sh
set -eu
export PATH="/opt/homebrew/bin:/usr/local/bin:${PATH:-}"
export COREPACK_ENABLE_DOWNLOAD_PROMPT=0
cd "$(CDPATH= cd -- "$(dirname "$0")" && pwd)"

reinstall=0
if ! cmp -s pnpm-lock.yaml node_modules/.musubicho-lock || [ pnpm-workspace.yaml -nt node_modules/.musubicho-lock ]; then
  corepack pnpm install --frozen-lockfile --ignore-scripts
  mkdir -p node_modules
  cp pnpm-lock.yaml node_modules/.musubicho-lock
  reinstall=1
fi

out="../Sources/AgentClient/Resources/agent.js"
if [ "$reinstall" -eq 1 ] || [ ! -f "$out" ] || [ -n "$(find src build.mjs package.json pnpm-lock.yaml tsconfig.json -type f -newer "$out" -print)" ]; then
  corepack pnpm run build
fi
