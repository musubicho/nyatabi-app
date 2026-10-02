#!/bin/sh
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [ "$1" = "--sync" ]; then
  BUILD="${DERIVED_DATA:-$ROOT/DerivedData}/Build/Intermediates.noindex"
  debug=$(cd App/Sources/Screen/Debug && ls *.swift | grep -v LocalAISettingsView | sed 's/\.swift$/.stringsdata/')
  sync() {
    files=$(find "$BUILD/$2" -name '*.stringsdata' ! -name 'ExtractedAppShortcutsMetadata.stringsdata' 2>/dev/null | grep -v -F "$debug")
    [ -n "$files" ] || { echo "no .stringsdata under $2; build first" >&2; exit 1; }
    set --  "$1" $(printf -- '--stringsdata %s ' $files)
    xcrun xcstringstool sync "$@"
  }
  sync App/Resources/Localizable.xcstrings Musubicho.build/Debug-iphonesimulator/Musubicho.build
  for target in LedgerDomain LedgerPersistence LedgerSync; do
    sync "Packages/LedgerKit/Sources/$target/Resources/Localizable.xcstrings" "LedgerKit.build/Debug-iphonesimulator/$target-t.build"
  done
fi

python3 - <<'EOF'
import json
catalogs = ['App/Resources/Localizable.xcstrings', 'App/Resources/InfoPlist.xcstrings'] + [
    f'Packages/LedgerKit/Sources/{t}/Resources/Localizable.xcstrings' for t in ['LedgerDomain', 'LedgerPersistence', 'LedgerSync']]
for path in catalogs:
    with open(path, encoding='utf-8') as file:
        text = file.read()
    try:
        canonical = json.dumps(json.loads(text), ensure_ascii=False, indent=2, separators=(',', ': '), sort_keys=True) + '\n'
    except ValueError:
        continue
    if canonical != text:
        with open(path, 'w', encoding='utf-8') as file:
            file.write(canonical)
        print(f'normalized {path}')
EOF

node --input-type=module - <<'EOF'
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';

const languages = ['zh-Hans', 'ja'];
const catalogs = [
  'App/Resources/Localizable.xcstrings',
  'App/Resources/InfoPlist.xcstrings',
  ...['LedgerDomain', 'LedgerPersistence', 'LedgerSync'].map((t) => `Packages/LedgerKit/Sources/${t}/Resources/Localizable.xcstrings`),
];
const scanned = ['App/Sources', 'Packages/LedgerKit/Sources'];
const skipped = ['App/Sources/Screen/Debug/Debug', 'App/Sources/Shared/KanjiNumber.swift', 'App/Sources/Screen/Debug/SyncDebugView.swift', 'Packages/LedgerKit/Sources/LedgerDomain/CategoryPresets.swift', 'Packages/LedgerKit/Sources/LedgerDomain/LedgerCovers.swift'];
const cjk = /"(?:[^"\\\n]|\\.)*[぀-ヿ㐀-鿿！-｠]/;
const problems = [];

const units = (localization) => {
  if (localization.stringUnit) return [localization.stringUnit];
  return Object.values(localization.variations ?? {}).flatMap((cases) => Object.values(cases).flatMap(units));
};

for (const path of catalogs) {
  let catalog;
  try { catalog = JSON.parse(readFileSync(path, 'utf8')); } catch (error) { problems.push(`${path}: ${error.message}`); continue; }
  if (catalog.sourceLanguage !== 'en') problems.push(`${path}: sourceLanguage is ${catalog.sourceLanguage}, expected en`);
  for (const [key, entry] of Object.entries(catalog.strings ?? {})) {
    if (entry.shouldTranslate === false) continue;
    if (entry.extractionState === 'stale') { problems.push(`${path}: stale key ${JSON.stringify(key)}`); continue; }
    for (const language of languages) {
      const localization = entry.localizations?.[language];
      const found = localization ? units(localization) : [];
      if (!found.length || found.some((unit) => unit.state !== 'translated' || !unit.value)) problems.push(`${path}: ${language} missing for ${JSON.stringify(key)}`);
    }
  }
}

const walk = (dir) => readdirSync(dir).flatMap((name) => {
  const path = join(dir, name);
  if (skipped.some((skip) => path.startsWith(skip))) return [];
  return statSync(path).isDirectory() ? walk(path) : path.endsWith('.swift') ? [path] : [];
});
for (const path of scanned.flatMap(walk)) {
  readFileSync(path, 'utf8').split('\n').forEach((line, index) => {
    if (!line.trimStart().startsWith('//') && !line.includes('verbatim:') && cjk.test(line)) problems.push(`${path}:${index + 1}: CJK literal: ${line.trim()}`);
  });
}

for (const problem of problems) console.log(problem);
console.log(problems.length ? `\n${problems.length} problem(s)` : 'l10n ok');
process.exit(problems.length ? 1 : 0);
EOF
