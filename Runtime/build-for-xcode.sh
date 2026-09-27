#!/bin/sh
set -eu
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
cd "$SRCROOT/Runtime"
if ! cmp -s package-lock.json node_modules/.musubicho-lock; then
  npm ci --ignore-scripts --no-audit --no-fund
  cp package-lock.json node_modules/.musubicho-lock
fi
npm run build
