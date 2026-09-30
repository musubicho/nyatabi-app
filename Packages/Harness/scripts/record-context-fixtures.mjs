import { execFileSync } from 'node:child_process';
import { mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { build } from 'rolldown';

const root = resolve(import.meta.dirname, '..');
mkdirSync(resolve(root, 'dist'), { recursive: true });
await build({ input: resolve(root, 'test/jsc/record.ts'), output: { file: resolve(root, 'dist/record.js'), format: 'iife' }, platform: 'browser', logLevel: 'warn' });
const jsc = '/System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc';
const fixtures = resolve(root, 'fixtures');
for (const locale of readdirSync(fixtures)) {
  for (const name of ['ledger-conversation', 'home-conversation', 'home-empty', 'compaction', 'prompts']) {
    const path = resolve(fixtures, locale, `${name}.json`);
    const output = execFileSync(jsc, [resolve(root, 'dist/record.js'), '--', path], { encoding: 'utf8', maxBuffer: 1 << 28 });
    if (output.startsWith('RECORD ERROR')) throw new Error(output);
    writeFileSync(path, output.slice(0, -1));
    console.log(`recorded ${locale}/${name}`);
  }
}
