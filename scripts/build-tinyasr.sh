#!/bin/bash
# Builds Packages/TinyASR/CTinyASR.xcframework from the tinyasr commit in Packages/TinyASR/TINYASR_COMMIT
# (github.com/dkaraush/tinyasr). The binary is never committed: xcodegen runs this first (preGenCommand), and the
# result is cached per commit in ~/Library/Caches/musubicho/tinyasr, so only a new commit compiles again (~30 s).
# Needs rustup; on CI (CI=true) a missing toolchain is installed.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PACKAGE="$ROOT/Packages/TinyASR"
COMMIT="$(tr -d '[:space:]' < "$PACKAGE/TINYASR_COMMIT")"
OUT="$PACKAGE/CTinyASR.xcframework"
STAMP="$PACKAGE/.xcframework-commit"
CACHE="$HOME/Library/Caches/musubicho/tinyasr/$COMMIT/CTinyASR.xcframework"
TARGETS=(aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin)

if [ -d "$OUT" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$COMMIT" ]; then exit 0; fi

if [ ! -d "$CACHE" ]; then
    [ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
    if ! command -v rustup >/dev/null; then
        if [ "${CI:-}" = "true" ]; then
            curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --no-modify-path
            . "$HOME/.cargo/env"
        else
            echo "build-tinyasr: rustup not found. Install it from https://rustup.rs, then run xcodegen generate again." >&2
            exit 1
        fi
    fi
    rustup target add "${TARGETS[@]}" >/dev/null

    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT
    git -C "$WORK" init -q src
    git -C "$WORK/src" fetch -q --depth 1 https://github.com/dkaraush/tinyasr "$COMMIT"
    git -C "$WORK/src" -c advice.detachedHead=false checkout -q FETCH_HEAD

    mkdir -p "$WORK/headers"
    cp "$WORK/src/include/tinyasr.h" "$WORK/headers/"
    cat > "$WORK/headers/module.modulemap" <<'EOF'
module CTinyASR {
    header "tinyasr.h"
    export *
}
EOF

    args=()
    for target in "${TARGETS[@]}"; do
        IPHONEOS_DEPLOYMENT_TARGET=26.0 MACOSX_DEPLOYMENT_TARGET=26.0 \
            cargo build --manifest-path "$WORK/src/Cargo.toml" --release --features c-api --target "$target" --quiet
        mkdir -p "$WORK/lib/$target"
        cp "$WORK/src/target/$target/release/libtinyasr.a" "$WORK/lib/$target/"
        # Debug info and local symbols are most of the archive; the app links only the exported C API.
        strip -S -x "$WORK/lib/$target/libtinyasr.a"
        args+=(-library "$WORK/lib/$target/libtinyasr.a" -headers "$WORK/headers")
    done

    # Built beside the cache and moved in, so an interrupted build never looks cached.
    xcodebuild -create-xcframework "${args[@]}" -output "$WORK/CTinyASR.xcframework" >/dev/null
    mkdir -p "$(dirname "$CACHE")"
    rm -rf "$CACHE"
    mv "$WORK/CTinyASR.xcframework" "$CACHE"
fi

rm -rf "$OUT"
cp -R "$CACHE" "$OUT"
echo "$COMMIT" > "$STAMP"
echo "build-tinyasr: CTinyASR.xcframework at $COMMIT"
