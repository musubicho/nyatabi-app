#!/bin/sh
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [ "$1" = "--sync" ]; then
  BUILD="${DERIVED_DATA:-$ROOT/DerivedData}/Build/Intermediates.noindex"
  sync() {
    catalog=$1
    shift
    files=$(python3 scripts/current-stringsdata.py "$BUILD" "$@")
    [ -n "$files" ] || { echo "no .stringsdata for $catalog; build first" >&2; exit 1; }
    set -- "$catalog" $(printf -- '--stringsdata %s ' $files)
    xcrun xcstringstool sync "$@"
  }
  sync App/Resources/Localizable.xcstrings Nyatabi.build/Debug-iphonesimulator/Nyatabi.build Nyatabi.build/Debug-iphonesimulator/NyatabiNotifications.build
  sync App/Share/Resources/Localizable.xcstrings Nyatabi.build/Debug-iphonesimulator/NyatabiShare.build
  sync App/Clip/Resources/Localizable.xcstrings Nyatabi.build/Debug-iphonesimulator/NyatabiClip.build
  sync App/LocationPush/Resources/Localizable.xcstrings Nyatabi.build/Debug-iphonesimulator/NyatabiLocationPush.build
  sync App/Widget/Resources/Localizable.xcstrings Nyatabi.build/Debug-iphonesimulator/NyatabiWidget.build
  sync App/Watch/Resources/Localizable.xcstrings Nyatabi.build/Debug-watchsimulator/NyatabiWatch.build Nyatabi.build/Debug-watchsimulator/NyatabiWatchWidget.build
  for target in LedgerDomain LedgerPersistence LedgerSync LedgerAgent; do
    sync "Packages/LedgerKit/Sources/$target/Resources/Localizable.xcstrings" "LedgerKit.build/Debug-iphonesimulator/$target-t.build"
  done
fi

python3 scripts/normalize-xcstrings.py

node --input-type=module - <<'EOF'
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';

const languages = ['zh-Hans', 'ja'];
const catalogs = [
  'App/Resources/Localizable.xcstrings',
  'App/Resources/InfoPlist.xcstrings',
  'App/Dev/Resources/InfoPlist.xcstrings',
  'App/QA/Resources/InfoPlist.xcstrings',
  'App/Share/Resources/Localizable.xcstrings',
  'App/Clip/Resources/Localizable.xcstrings',
  'App/LocationPush/Resources/Localizable.xcstrings',
  'App/Widget/Resources/Localizable.xcstrings',
  'App/Widget/Resources/InfoPlist.xcstrings',
  'App/Watch/Resources/Localizable.xcstrings',
  'App/Watch/Resources/InfoPlist.xcstrings',
  ...['LedgerDomain', 'LedgerPersistence', 'LedgerSync', 'LedgerAgent'].map((t) => `Packages/LedgerKit/Sources/${t}/Resources/Localizable.xcstrings`),
];
const scanned = ['App/Sources', 'App/Shared', 'App/Clip', 'App/Share', 'App/LocationPush', 'App/Watch', 'App/Widget', 'Packages/LedgerKit/Sources'];
const skipped = ['App/Sources/Screen/Debug/Debug', 'App/Sources/Features/Debug/Seed/', 'App/Sources/Features/Debug/Promo/Bangkok/', 'App/Sources/Shared/KanjiNumber.swift', 'App/Sources/Features/Chat/Composer/Dictation/LedgerDictationRules.swift', 'App/Sources/Features/Chat/Composer/Dictation/PhoneticMatcher.swift', 'Packages/LedgerKit/Sources/LedgerDomain/CategoryPresets.swift', 'Packages/LedgerKit/Sources/LedgerDomain/LedgerCovers.swift'];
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

const infoCatalogs = {
  'App/Dev/Resources/InfoPlist.xcstrings': 'Dev',
  'App/QA/Resources/InfoPlist.xcstrings': 'QA',
};
const nameKeys = new Set(['CFBundleDisplayName', 'CFBundleName']);
const sharedStrings = (catalog) => JSON.stringify(Object.fromEntries(
  Object.entries(catalog.strings ?? {}).filter(([key]) => !nameKeys.has(key)),
));
const sharedCatalog = JSON.parse(readFileSync('App/Resources/InfoPlist.xcstrings', 'utf8'));
for (const [path, suffix] of Object.entries(infoCatalogs)) {
  const catalog = JSON.parse(readFileSync(path, 'utf8'));
  if (sharedStrings(catalog) !== sharedStrings(sharedCatalog)) problems.push(`${path}: differs from App/Resources/InfoPlist.xcstrings outside CFBundleDisplayName/CFBundleName`);
  for (const key of nameKeys) {
    for (const language of ['en', ...languages]) {
      const value = catalog.strings?.[key]?.localizations?.[language]?.stringUnit?.value;
      if (!value?.endsWith(` ${suffix}`)) problems.push(`${path}: ${key} ${language} must end with " ${suffix}"`);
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
