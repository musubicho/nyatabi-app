#!/bin/sh
set -eu
export PATH="${N_PREFIX:-$HOME/.n}/bin:/opt/homebrew/bin:/usr/local/bin:${PATH:-}"
export COREPACK_ENABLE_DOWNLOAD_PROMPT=0
cd "$(CDPATH= cd -- "$(dirname "$0")" && pwd)"
root="../../.."

reinstall=0
if ! cmp -s "$root/pnpm-lock.yaml" "$root/node_modules/.musubicho-lock" || [ "$root/pnpm-workspace.yaml" -nt "$root/node_modules/.musubicho-lock" ]; then
  (cd "$root" && corepack pnpm install --frozen-lockfile --ignore-scripts)
  mkdir -p "$root/node_modules"
  cp "$root/pnpm-lock.yaml" "$root/node_modules/.musubicho-lock"
  reinstall=1
fi

out="../Sources/AgentClient/Resources/agent.js"
if [ "$reinstall" -eq 1 ] || [ ! -f "$out" ] || [ ! -f "../Sources/AgentClient/Resources/card-runtime.js" ] || [ -n "$(find src build.mjs package.json tsconfig.json ../../Harness/src ../../Harness/package.json "$root/pnpm-lock.yaml" -type f -newer "$out" -print)" ]; then
  corepack pnpm run build
fi

SOURCE_PACKAGES_DIR="${BUILD_DIR:+$BUILD_DIR/../../SourcePackages}" node "$root/scripts/generate-licenses.mjs"
