// Second-pass manifest for the dictation bench: each clip's terms cut down to the ones picked (correct-lib pickTerms)
// for a first-pass transcript, for engines that only honour a short list (Apple's DictationTranscriber).
// Usage: node evals/dictation/pick-terms.ts <manifest.json> <first-pass.jsonl> <out-manifest.json>
import { readFileSync, writeFileSync } from 'node:fs';
import { pickTerms } from './correct-lib.ts';

const [manifestPath, firstPass, out] = process.argv.slice(2);
if (!out) throw new Error('usage: pick-terms.ts <manifest.json> <first-pass.jsonl> <out-manifest.json>');
const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
const texts = new Map(readFileSync(firstPass, 'utf8').trim().split('\n').map((line) => {
  const row = JSON.parse(line);
  return [row.id, row.text ?? ''];
}));
manifest.clips = manifest.clips.map((clip: { id: string; context: string[]; terms: string[] }) => ({
  ...clip, terms: pickTerms(texts.get(clip.id) ?? '', clip.context, clip.terms),
}));
writeFileSync(out, JSON.stringify(manifest, null, 1));
const counts = manifest.clips.map((clip: { terms: string[] }) => clip.terms.length);
console.log(`picked terms per clip: mean ${(counts.reduce((a: number, b: number) => a + b, 0) / counts.length).toFixed(1)}, none for ${counts.filter((n: number) => !n).length}`);
