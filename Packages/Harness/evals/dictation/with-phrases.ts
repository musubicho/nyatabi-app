// Adds a fixed list of bookkeeping phrases (scenario/phrases.json) to every clip's terms, for the recognizers' contextual
// strings: the words they mishear in ledger talk (付的 as 负的, 平分 as 评分) are not ledger names.
// Usage: node evals/dictation/with-phrases.ts <manifest> <out-manifest> [phrases.json]
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const [manifestPath, outPath, phrasesPath = join(import.meta.dirname, 'scenario', 'phrases.json')] = process.argv.slice(2);
if (!manifestPath || !outPath) throw new Error('usage: with-phrases.ts <manifest> <out-manifest> [phrases.json]');
const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
const phrases = JSON.parse(readFileSync(phrasesPath, 'utf8')) as string[];
manifest.clips = manifest.clips.map((clip: { terms?: string[] }) => ({ ...clip, terms: [...new Set([...(clip.terms ?? []), ...phrases])] }));
writeFileSync(outPath, JSON.stringify(manifest, null, 1));
console.log(`${manifest.clips.length} clips, +${phrases.length} phrases → ${outPath}`);
