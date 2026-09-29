import { execFileSync } from 'node:child_process';
import { mkdirSync } from 'node:fs';
import { resolve } from 'node:path';
import { build } from 'rolldown';

const root = resolve(import.meta.dirname, '..');
mkdirSync(resolve(root, 'dist'), { recursive: true });
await build({ input: resolve(root, 'test/jsc/parity.ts'), output: { file: resolve(root, 'dist/parity.js'), format: 'iife' }, platform: 'browser', logLevel: 'warn' });
const jsc = '/System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc';
const output = execFileSync(jsc, [resolve(root, 'dist/parity.js'), '--', resolve(root, 'fixtures')], { encoding: 'utf8', maxBuffer: 1 << 26 });
process.stdout.write(output);
if (!output.trimEnd().endsWith('PARITY OK')) process.exit(1);
