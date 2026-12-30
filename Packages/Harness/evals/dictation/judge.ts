// Judges dictation transcripts against Typeless's final text with Codex (codex exec, structured output), and scores a
// mixed error rate (CJK characters + Latin words) as a second, stricter number. Full judge notes and texts stay in the
// private run dir; <results-dir> gets numbers and clip ids only.
// Usage: node evals/dictation/judge.ts <manifest.json> <private-run-dir> <results-dir> <engine>...
// EVAL_MODEL picks the Codex model (unset: Codex's configured default); JUDGE_BATCH (20) clips per call, JUDGE_JOBS (4).
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { promisify } from 'node:util';
import { summarize } from './metrics.ts';

const run = promisify(execFile);
const [manifestPath, privateDir, outDir, ...engines] = process.argv.slice(2);
if (!engines.length) throw new Error('usage: judge.ts <manifest> <private-run-dir> <results-dir> <engine>...');
const batchSize = Number(process.env.JUDGE_BATCH ?? 10);
const jobs = Number(process.env.JUDGE_JOBS ?? 4);
const model = process.env.EVAL_MODEL;

interface Clip { id: string; duration: number; bucket: string; codeSwitched: boolean; ref: string }
interface Hyp { id: string; engine: string; text: string | null; error: string | null; decodeMs: number }
export interface Grade { meaning: number; errors: { kind: string; ref: string; hyp: string }[] }

const manifest = JSON.parse(readFileSync(manifestPath, 'utf8')) as { clips: Clip[]; seed: string; pool: number; corpus?: string; reference?: string };
// With gold.json beside the manifest (verify-gold.ts), the reference is Typeless's text as Codex checked it against the
// audio; clips it could not hear or found unusable are left out.
const goldPath = join(dirname(manifestPath), 'gold.json');
const gold = existsSync(goldPath) && process.env.JUDGE_REF !== 'typeless'
  ? JSON.parse(readFileSync(goldPath, 'utf8')) as Record<string, { heard: boolean; verdict: string; gold: string }> : undefined;
const reference = gold
  ? { kind: manifest.reference ?? 'Typeless text checked against the audio by Codex', fixed: Object.values(gold).filter((entry) => entry.heard && entry.verdict === 'wrong').length }
  : { kind: 'Typeless final text', fixed: 0 };
if (gold) {
  manifest.clips = manifest.clips.flatMap((clip) => {
    const entry = gold[clip.id];
    return entry?.heard && entry.verdict !== 'unusable' && entry.gold.trim() ? [{ ...clip, ref: entry.gold }] : [];
  });
}
const hyps = new Map<string, Map<string, Hyp>>();
for (const engine of engines) {
  const rows = readFileSync(join(privateDir, engine + '.jsonl'), 'utf8').trim().split('\n').map((line) => JSON.parse(line) as Hyp);
  hyps.set(engine, new Map(rows.map((row) => [row.id, row])));
}
const clips = manifest.clips.filter((clip) => engines.every((engine) => hyps.get(engine)?.has(clip.id)));

const instructions = `You grade speech recognition output. For each clip you get REF, the final text of a cloud dictation product
for the same audio, and several hypotheses (labelled) from other recognizers. REF was polished: it drops fillers
(嗯, 啊, 那个, 就是), false starts and repetitions, fixes punctuation, and may lightly rephrase. Treat REF as the
best record of what the speaker said and meant, not as a verbatim transcript.

For each hypothesis list its recognition errors: words that differ from what the speaker said, judged by REF.
Do NOT count: punctuation, spaces, letter case, full/half width, simplified vs traditional forms, Chinese numerals vs
digits or other ways of writing the same number, fillers, repetitions or false starts REF removed, or small wording
differences that REF's polishing explains.
Kinds: "term" = a name, product, English or technical word wrong (an English word written as Chinese characters or
misspelt counts); "word" = another wrong word, e.g. a homophone; "missing" = something said that is absent;
"extra" = content that was not said; "number" = a wrong number. One error per wrong span; ref/hyp quote the spans
("" when absent).
meaning: 3 = a reader gets exactly what the speaker meant; 2 = small slips, meaning still clear; 1 = part of it is
misunderstood or must be fixed by hand; 0 = mostly wrong or empty.
Grade each hypothesis on its own; return a grade for every label of every clip. Do not run commands or read files.`;

const schema = {
  type: 'object', additionalProperties: false, required: ['clips'],
  properties: { clips: { type: 'array', items: {
    type: 'object', additionalProperties: false, required: ['clip', 'grades'],
    properties: { clip: { type: 'string' }, grades: { type: 'array', items: {
      type: 'object', additionalProperties: false, required: ['label', 'meaning', 'errors'],
      properties: {
        label: { type: 'string' }, meaning: { type: 'integer' },
        errors: { type: 'array', items: {
          type: 'object', additionalProperties: false, required: ['kind', 'ref', 'hyp'],
          properties: { kind: { type: 'string', enum: ['term', 'word', 'missing', 'extra', 'number'] }, ref: { type: 'string' }, hyp: { type: 'string' } },
        } },
      },
    } } },
  } } },
};

// Hypotheses go out in a per-clip shuffled order under neutral labels, so the judge cannot learn which engine is which.
// Engines with the same text share one label, so identical output always gets the same grade.
function labelled(clip: Clip) {
  const texts = [...new Set(engines.map((engine) => hyps.get(engine)?.get(clip.id)?.text ?? ''))]
    .sort((a, b) => createHash('sha256').update(clip.id + a).digest('hex').localeCompare(createHash('sha256').update(clip.id + b).digest('hex')));
  return engines.map((engine) => {
    const text = hyps.get(engine)?.get(clip.id)?.text ?? '';
    return { engine, label: String.fromCharCode(65 + texts.indexOf(text)), text };
  });
}

const work = mkdtempSync(join(tmpdir(), 'dictation-judge-'));
writeFileSync(join(work, 'schema.json'), JSON.stringify(schema));
const cacheDir = join(privateDir, 'judge');
mkdirSync(cacheDir, { recursive: true });

async function judge(batch: Clip[], attempt = 0): Promise<Map<string, Map<string, Grade>>> {
  const items = batch.map((clip, index) => ({ clip, key: 'c' + (index + 1), hyps: labelled(clip) }));
  const prompt = instructions + '\n\n' + items.map((item) => [`## ${item.key}`, `REF: ${item.clip.ref}`,
    ...[...new Map(item.hyps.map((hyp) => [hyp.label, hyp.text])).entries()].sort().map(([label, text]) => `${label}: ${text || '(empty)'}`)].join('\n')).join('\n\n');
  const id = createHash('sha256').update(prompt + (model ?? '')).digest('hex').slice(0, 16);
  const cached = join(cacheDir, id + '.json');
  if (!existsSync(cached)) {
    const last = join(work, id + '.out.json');
    const args = ['exec', '--ephemeral', '--skip-git-repo-check', '-s', 'read-only', '-C', work,
      '--output-schema', join(work, 'schema.json'), '-o', last, ...(model ? ['-m', model] : []), '-'];
    const child = run('codex', args, { maxBuffer: 64 << 20, timeout: 15 * 60_000 });
    child.child.stdin?.end(prompt);
    await child;
    writeFileSync(cached, JSON.stringify({ prompt, answer: JSON.parse(readFileSync(last, 'utf8')) }, null, 1));
  }
  const answer = JSON.parse(readFileSync(cached, 'utf8')).answer as { clips: { clip: string; grades: ({ label: string } & Grade)[] }[] };
  const out = new Map<string, Map<string, Grade>>();
  for (const item of items) {
    const graded = answer.clips.find((entry) => entry.clip === item.key);
    const byEngine = new Map<string, Grade>();
    for (const hyp of item.hyps) {
      const grade = graded?.grades.find((entry) => entry.label === hyp.label);
      if (grade) byEngine.set(hyp.engine, { meaning: grade.meaning, errors: grade.errors });
    }
    if (byEngine.size === engines.length) out.set(item.clip.id, byEngine);
  }
  const missing = batch.filter((clip) => !out.has(clip.id));
  if (missing.length && attempt < 2) for (const [key, value] of await judge(missing, attempt + 1)) out.set(key, value);
  return out;
}

const batches: Clip[][] = [];
for (let index = 0; index < clips.length; index += batchSize) batches.push(clips.slice(index, index + batchSize));
const grades = new Map<string, Map<string, Grade>>();
let next = 0;
let done = 0;
await Promise.all(Array.from({ length: jobs }, async () => {
  while (next < batches.length) {
    const batch = batches[next++];
    for (const [key, value] of await judge(batch)) grades.set(key, value);
    console.log(`judged ${++done}/${batches.length}`);
  }
}));

const rows = clips.map((clip) => ({
  ...clip,
  results: Object.fromEntries(engines.map((engine) => [engine, { hyp: hyps.get(engine)?.get(clip.id), grade: grades.get(clip.id)?.get(engine) }])),
}));
writeFileSync(join(privateDir, 'judged.json'), JSON.stringify(rows, null, 1));
const { raw, markdown } = summarize(rows, engines, {
  model: model ?? 'Codex default', manifest: { seed: manifest.seed, pool: manifest.pool, clips: manifest.clips.length, corpus: manifest.corpus }, reference,
});
mkdirSync(outDir, { recursive: true });
writeFileSync(join(outDir, 'raw.json'), JSON.stringify(raw, null, 1));
writeFileSync(join(outDir, 'summary.md'), markdown);
console.log(markdown);
