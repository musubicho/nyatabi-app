// The correction stage of the dictation bench: an LLM fixes the recognized text using the user's dictionary and earlier
// dictations. Three steps, all on the private run dir:
//   input <manifest> <run-dir> <source>...   → correct-input.json: per clip and ASR source, the text, the earlier
//                                              dictations and up to 25 dictionary terms picked for that text
//   codex <run-dir> [source…]                 → codex.raw.json: Codex as the corrector (an upper bound; not shippable)
//   collect <run-dir> <corrector>             → <source>+<corrector>.jsonl per source, after the guards
// The on-device corrector (Apple Foundation Models) runs on an iPhone: Corrector/run.sh writes fm.raw.json.
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';
import { chooseInstructions, guard, instructions, type Item, pickTerms, prompt } from './correct-lib.ts';

interface Raw { key: string; text: string | null; error?: string | null; ms: number }
const [command, ...args] = process.argv.slice(2);
const read = (path: string) => JSON.parse(readFileSync(path, 'utf8'));

if (command === 'input') {
  const [manifestPath, runDir, ...sources] = args;
  const clips = read(manifestPath).clips as { id: string; context: string[]; terms: string[] }[];
  const items: Item[] = [];
  for (const source of sources) {
    const hyps = new Map(readFileSync(join(runDir, source + '.jsonl'), 'utf8').trim().split('\n').map((line) => {
      const row = JSON.parse(line);
      return [row.id, row.text as string | null];
    }));
    for (const clip of clips) {
      const text = hyps.get(clip.id);
      if (!text) continue;
      items.push({ key: source + ':' + clip.id, id: clip.id, source, text, context: clip.context, terms: pickTerms(text, clip.context, clip.terms) });
    }
  }
  writeFileSync(join(runDir, 'correct-input.json'), JSON.stringify({ instructions, items: items.map((item) => ({ ...item, prompt: prompt(item) })) }, null, 1));
  console.log(`${items.length} items → ${join(runDir, 'correct-input.json')}`);
} else if (command === 'choose-input') {
  // Items for the multiple-choice corrector: the transcript with numbered spans and the terms each may be (from
  // DictationProbe candidates). Clips without candidates need no model and pass through.
  const [manifestPath, runDir, source] = args;
  const clips = new Map((read(manifestPath).clips as { id: string; context: string[] }[]).map((clip) => [clip.id, clip]));
  const rows = readFileSync(join(runDir, `cand-${source}.jsonl`), 'utf8').trim().split('\n').map((line) => JSON.parse(line)) as
    { id: string; text: string; candidates: { start: number; end: number; span: string; term: string }[] }[];
  const items = rows.map((row) => {
    const spans: { start: number; end: number; span: string; options: string[] }[] = [];
    for (const candidate of row.candidates) {
      const same = spans.find((span) => span.start === candidate.start && span.end === candidate.end);
      if (same) same.options.push(candidate.term);
      else spans.push({ start: candidate.start, end: candidate.end, span: candidate.span, options: [candidate.term] });
    }
    return { key: source + ':' + row.id, id: row.id, source, text: row.text, context: clips.get(row.id)?.context ?? [], spans };
  });
  writeFileSync(join(runDir, `choose-${source}.json`), JSON.stringify({ instructions: chooseInstructions, items }, null, 1));
  console.log(`${items.length} items, ${items.filter((item) => item.spans.length).length} with spans → ${join(runDir, `choose-${source}.json`)}`);
} else if (command === 'choose-oracle') {
  // The ceiling of the multiple-choice step: per span, the option the reference contains (and the span it replaces it
  // does not), else keep. Writes oracle-choose-<source>.raw.json for choose-collect.
  const [goldPath, runDir, source] = args;
  const gold = read(goldPath) as Record<string, { gold: string }>;
  const items = read(join(runDir, `choose-${source}.json`)).items as { key: string; id: string; spans: { span: string; options: string[] }[] }[];
  const rows = items.map((item) => {
    const reference = gold[item.id]?.gold ?? '';
    return { key: item.key, picks: item.spans.map((span) => reference.includes(span.span) ? 0 : span.options.findIndex((option) => reference.includes(option)) + 1), ms: 0 };
  });
  writeFileSync(join(runDir, `oracle-choose-${source}.raw.json`), JSON.stringify(rows, null, 1));
  console.log(`${rows.flatMap((row) => row.picks).filter(Boolean).length} picks → ${join(runDir, `oracle-choose-${source}.raw.json`)}`);
} else if (command === 'choose-collect') {
  // <picker>-<source>.raw.json rows (picker fm-choose by default) carry the picked option per span; apply them in code.
  const [runDir, source, picker = 'fm-choose'] = args;
  const items = read(join(runDir, `choose-${source}.json`)).items as { key: string; id: string; source: string; text: string; spans: { start: number; end: number; options: string[] }[] }[];
  const raw = new Map((read(join(runDir, `${picker}-${source}.raw.json`)) as { key: string; picks: number[] | null; error?: string | null; ms: number }[]).map((row) => [row.key, row]));
  const lines = items.map((item) => {
    const row = raw.get(item.key);
    const characters = [...item.text];
    let text = '';
    let at = 0;
    item.spans.forEach((span, index) => {
      const pick = row?.picks?.[index] ?? 0;
      text += characters.slice(at, span.start).join('') + (pick > 0 && pick <= span.options.length ? span.options[pick - 1] : characters.slice(span.start, span.end).join(''));
      at = span.end;
    });
    text += characters.slice(at).join('');
    return JSON.stringify({ id: item.id, engine: item.source + '+' + picker, text, error: row?.error ?? null, decodeMs: row?.ms ?? 0 });
  });
  writeFileSync(join(runDir, `${source}+${picker}.jsonl`), lines.join('\n') + '\n');
  console.log(`${lines.length} → ${join(runDir, `${source}+${picker}.jsonl`)}`);
} else if (command === 'codex') {
  await codex(args[0], args.slice(1));
} else if (command === 'collect') {
  // --no-guard: the corrector's reply as it is, to <source>+<corrector>-raw.jsonl (what the guards cost).
  const [runDir, corrector, flag] = args;
  const unguarded = flag === '--no-guard';
  const items = read(join(runDir, 'correct-input.json')).items as Item[];
  const raw = new Map((read(join(runDir, corrector + '.raw.json')) as Raw[]).map((row) => [row.key, row]));
  const counts: Record<string, Record<string, number>> = {};
  for (const source of [...new Set(items.map((item) => item.source))]) {
    const lines = items.filter((item) => item.source === source).flatMap((item) => {
      const row = raw.get(item.key);
      if (!row) return [];
      const result = unguarded ? { text: row.text || item.text, kept: row.text ? 'raw' : 'empty' } : guard(item.text, row.text);
      counts[source] ??= {};
      counts[source][result.kept] = (counts[source][result.kept] ?? 0) + 1;
      return [JSON.stringify({ id: item.id, engine: source + '+' + corrector + (unguarded ? '-raw' : ''), text: result.text, kept: result.kept, error: row.error ?? null, decodeMs: row.ms })];
    });
    writeFileSync(join(runDir, `${source}+${corrector}${unguarded ? '-raw' : ''}.jsonl`), lines.join('\n') + '\n');
  }
  if (!unguarded) writeFileSync(join(runDir, corrector + '.guards.json'), JSON.stringify(counts, null, 1));
  console.log(JSON.stringify(counts));
} else {
  throw new Error('usage: correct.ts input|codex|collect …');
}

// Codex corrects 25 messages per call (each on its own), with the same instructions and prompt as the phone.
async function codex(runDir: string, sources: string[]) {
  const run = promisify(execFile);
  const items = (read(join(runDir, 'correct-input.json')).items as (Item & { prompt: string })[])
    .filter((item) => !sources.length || sources.includes(item.source));
  const work = mkdtempSync(join(tmpdir(), 'dictation-correct-'));
  const schema = { type: 'object', additionalProperties: false, required: ['items'], properties: { items: { type: 'array', items: {
    type: 'object', additionalProperties: false, required: ['key', 'text'], properties: { key: { type: 'string' }, text: { type: 'string' } } } } } };
  writeFileSync(join(work, 'schema.json'), JSON.stringify(schema));
  const cache = join(runDir, 'codex-correct');
  mkdirSync(cache, { recursive: true });
  const batches: typeof items[] = [];
  for (let index = 0; index < items.length; index += 25) batches.push(items.slice(index, index + 25));
  const out: Raw[] = [];
  let next = 0;
  await Promise.all(Array.from({ length: 4 }, async () => {
    while (next < batches.length) {
      const batch = batches[next++];
      const text = instructions + '\nEach item below is a separate message with its own dictionary and earlier messages; correct each on its own and return every key. Do not run commands or read files.\n\n'
        + batch.map((item, index) => `## m${index + 1}\n${item.prompt}`).join('\n\n');
      const id = createHash('sha256').update(text + (process.env.EVAL_MODEL ?? '')).digest('hex').slice(0, 16);
      const cached = join(cache, id + '.json');
      const started = Date.now();
      if (!existsSync(cached)) {
        const last = join(work, id + '.out.json');
        const child = run('codex', ['exec', '--ephemeral', '--skip-git-repo-check', '-s', 'read-only', '-C', work, '--output-schema', join(work, 'schema.json'),
          '-o', last, ...(process.env.EVAL_MODEL ? ['-m', process.env.EVAL_MODEL] : []), '-'], { maxBuffer: 64 << 20, timeout: 15 * 60_000 });
        child.child.stdin?.end(text);
        await child;
        writeFileSync(cached, readFileSync(last, 'utf8'));
      }
      const answer = read(cached).items as { key: string; text: string }[];
      const ms = (Date.now() - started) / batch.length;
      batch.forEach((item, index) => out.push({ key: item.key, text: answer.find((entry) => entry.key === 'm' + (index + 1))?.text ?? null, ms }));
      console.log(`corrected ${out.length}/${items.length}`);
    }
  }));
  writeFileSync(join(runDir, 'codex.raw.json'), JSON.stringify(out, null, 1));
}
