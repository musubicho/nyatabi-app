#!/bin/sh
# Dictation bench: the app's dictation engines on your own Typeless recordings, with the dictionary and earlier
# dictations injected at recognition time and an LLM correction afterwards, judged by Codex against Typeless's final text.
# Usage: sh evals/dictation/run.sh <results-dir>        (from Packages/Harness)
#   IPHONE=<UDID>  also runs the on-device correction (Apple Foundation Models) on that unlocked, cabled iPhone
#   EVAL_MODEL     Codex model for the judge and the Codex corrector (unset: Codex's default)
# The corpus (audio, Typeless text and dictionary, transcripts, judge notes) stays in $DICTATION_BENCH_DIR
# (default ~/Library/Caches/musubicho/dictation-bench); only numbers and clip ids go to <results-dir>.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../../.." && pwd)
out=$1
bench=${DICTATION_BENCH_DIR:-$HOME/Library/Caches/musubicho/dictation-bench}
run="$bench/runs/$(basename "$out")"
revision=0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239
mkdir -p "$bench/models" "$run" "$out"

"$root/scripts/build-tinyasr.sh"
for name in zh.tzf silero_vad.onnx; do
  if [ ! -f "$bench/models/$name" ]; then
    curl -fsSL "https://huggingface.co/TelegramMessenger/TinyASR/resolve/$revision/models/$name.gz" | gunzip > "$bench/models/$name.part"
    mv "$bench/models/$name.part" "$bench/models/$name"
  fi
done
node "$here/typeless-dictionary.ts" "$bench"
node "$here/make-corpus.ts" "$bench"
# References: Codex listens to every clip and fixes Typeless's text (cached; skip with SKIP_GOLD=1).
[ -n "${SKIP_GOLD:-}" ] || node "$here/verify-gold.ts" "$bench"

swift build -c release --package-path "$here/Probe"
probe="$here/Probe/.build/release/DictationProbe"
models="$bench/models/zh.tzf $bench/models/silero_vad.onnx"
# First pass: plain engines, and TinyASR with every dictionary term plus the earlier dictations.
for engine in tinyasr-live tinyasr-bias apple apple-dict; do
  [ -s "$run/$engine.jsonl" ] || "$probe" "$engine" "$bench/manifest.json" "$run/$engine.jsonl" $models
done
# Second pass: only the terms picked for the first-pass text (Apple's DictationTranscriber ignores a long list).
node "$here/pick-terms.ts" "$bench/manifest.json" "$run/tinyasr-live.jsonl" "$run/manifest-picked-tinyasr.json"
node "$here/pick-terms.ts" "$bench/manifest.json" "$run/apple.jsonl" "$run/manifest-picked-apple.json"
[ -s "$run/tinyasr-pick.jsonl" ] || "$probe" tinyasr-bias "$run/manifest-picked-tinyasr.json" "$run/tinyasr-pick.jsonl" $models
[ -s "$run/apple-dict-bias.jsonl" ] || "$probe" apple-dict-bias "$run/manifest-picked-apple.json" "$run/apple-dict-bias.jsonl"

# Correction: Codex (upper bound) and, with IPHONE, Apple Foundation Models on the phone; same prompt and guards.
node "$here/correct.ts" input "$bench/manifest.json" "$run" tinyasr-live tinyasr-bias tinyasr-pick apple apple-dict-bias
[ -s "$run/codex.raw.json" ] || node "$here/correct.ts" codex "$run" tinyasr-live tinyasr-pick apple apple-dict-bias
node "$here/correct.ts" collect "$run" codex
pipelines="tinyasr-live tinyasr-bias tinyasr-pick tinyasr-live+codex tinyasr-pick+codex apple apple-dict apple-dict-bias apple+codex apple-dict-bias+codex"
if [ -n "${IPHONE:-}" ]; then
  [ -s "$run/fm.raw.json" ] || sh "$here/Corrector/run.sh" "$IPHONE" "$run"
  node "$here/correct.ts" collect "$run" fm
  pipelines="$pipelines tinyasr-live+fm tinyasr-bias+fm tinyasr-pick+fm apple+fm apple-dict-bias+fm"
fi
node "$here/judge.ts" "$bench/manifest.json" "$run" "$out" $pipelines
