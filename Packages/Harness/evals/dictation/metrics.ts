// Numbers for the dictation bench: judge grades and a mixed error rate per engine, overall and by group.
// Only clip ids and numbers leave this file's output; no text.

interface Grade { meaning: number; errors: { kind: string; ref: string; hyp: string }[] }
interface Result { hyp?: { text: string | null; error: string | null; decodeMs: number }; grade?: Grade }
interface Row { id: string; duration: number; bucket: string; codeSwitched: boolean; ref: string; results: Record<string, Result> }

// CJK characters one by one, Latin letters and digits as words; punctuation, spaces and case ignored.
export function tokens(text: string): string[] {
  const normal = text.normalize('NFKC').toLowerCase();
  return normal.match(/[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]|[\p{L}\p{N}]+/gu) ?? [];
}

export function distance(a: string[], b: string[]): number {
  let previous = Array.from({ length: b.length + 1 }, (_, index) => index);
  for (let i = 1; i <= a.length; i++) {
    const current = [i];
    for (let j = 1; j <= b.length; j++) {
      current[j] = Math.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
    }
    previous = current;
  }
  return previous[b.length];
}

function stats(rows: Row[], engine: string) {
  const graded = rows.filter((row) => row.results[engine]?.grade);
  const grades = graded.map((row) => row.results[engine].grade as Grade);
  const count = (kind?: string) => grades.reduce((sum, grade) => sum + grade.errors.filter((error) => !kind || error.kind === kind).length, 0);
  const refTokens = rows.reduce((sum, row) => sum + tokens(row.ref).length, 0);
  const edits = rows.reduce((sum, row) => sum + distance(tokens(row.ref), tokens(row.results[engine]?.hyp?.text ?? '')), 0);
  const audio = rows.reduce((sum, row) => sum + row.duration, 0);
  const decode = rows.reduce((sum, row) => sum + (row.results[engine]?.hyp?.decodeMs ?? 0), 0) / 1000;
  const share = (test: (grade: Grade) => boolean) => grades.length ? grades.filter(test).length / grades.length : 0;
  return {
    clips: rows.length,
    graded: grades.length,
    failed: rows.filter((row) => row.results[engine]?.hyp?.error || !row.results[engine]?.hyp?.text).length,
    meaningMean: grades.length ? grades.reduce((sum, grade) => sum + grade.meaning, 0) / grades.length : 0,
    exact: share((grade) => grade.meaning === 3),
    needsFix: share((grade) => grade.meaning <= 1),
    cleanClips: share((grade) => grade.errors.length === 0),
    errorsPerClip: grades.length ? count() / grades.length : 0,
    termErrorsPerClip: grades.length ? count('term') / grades.length : 0,
    errorsByKind: Object.fromEntries(['term', 'word', 'missing', 'extra', 'number'].map((kind) => [kind, count(kind)])),
    mixedErrorRate: refTokens ? edits / refTokens : 0,
    speedX: decode ? audio / decode : 0,
  };
}

const pct = (value: number) => (value * 100).toFixed(1) + '%';

function table(title: string, groups: [string, Row[]][], engines: string[]): string {
  const lines = [`### ${title}`, '', '| Group | Engine | Clips | Meaning (0–3) | Exact meaning | Needs fixing | No errors | Errors / clip | Term errors / clip | Mixed error rate |', '|---|---|---|---|---|---|---|---|---|---|'];
  for (const [name, rows] of groups) {
    for (const engine of engines) {
      const s = stats(rows, engine);
      lines.push(`| ${name} | ${engine} | ${s.graded}/${s.clips} | ${s.meaningMean.toFixed(2)} | ${pct(s.exact)} | ${pct(s.needsFix)} | ${pct(s.cleanClips)} | ${s.errorsPerClip.toFixed(2)} | ${s.termErrorsPerClip.toFixed(2)} | ${pct(s.mixedErrorRate)} |`);
    }
  }
  return lines.join('\n');
}

// For a corrected pipeline (source+corrector): clips its meaning grade went up or down from the source's.
function effect(rows: Row[], engine: string): string | undefined {
  const source = engine.split('+')[0];
  if (source === engine || !rows.some((row) => row.results[source])) return undefined;
  let better = 0;
  let worse = 0;
  let changed = 0;
  for (const row of rows) {
    const before = row.results[source];
    const after = row.results[engine];
    if (!before?.grade || !after?.grade) continue;
    if (before.hyp?.text !== after.hyp?.text) changed++;
    if (after.grade.meaning > before.grade.meaning) better++;
    if (after.grade.meaning < before.grade.meaning) worse++;
  }
  const decode = rows.map((row) => row.results[engine]?.hyp?.decodeMs ?? 0).sort((a, b) => a - b);
  const median = decode[Math.floor(decode.length / 2)] ?? 0;
  return `| ${engine} | ${changed} | ${better} | ${worse} | ${(median / 1000).toFixed(2)} s |`;
}

export function summarize(rows: Row[], engines: string[], meta: { model: string; manifest: { seed: string; pool: number; clips: number; corpus?: string }; reference: { kind: string; fixed: number } }) {
  const groups: Record<string, Row[]> = {
    all: rows,
    'Chinese only': rows.filter((row) => !row.codeSwitched),
    'with English': rows.filter((row) => row.codeSwitched),
  };
  const buckets = [...new Set(rows.map((row) => row.bucket))].map((bucket) => [bucket, rows.filter((row) => row.bucket === bucket)] as [string, Row[]]);
  const raw = {
    date: new Date().toISOString(),
    judge: meta.model,
    reference: meta.reference,
    corpus: meta.manifest,
    engines: Object.fromEntries(engines.map((engine) => [engine, Object.fromEntries(Object.entries(groups).map(([name, group]) => [name, stats(group, engine)]))])),
    clips: rows.map((row) => ({
      id: row.id, duration: row.duration, bucket: row.bucket, codeSwitched: row.codeSwitched, refTokens: tokens(row.ref).length,
      results: Object.fromEntries(engines.map((engine) => {
        const result = row.results[engine];
        return [engine, {
          failed: Boolean(result?.hyp?.error || !result?.hyp?.text),
          decodeMs: Math.round(result?.hyp?.decodeMs ?? 0),
          edits: distance(tokens(row.ref), tokens(result?.hyp?.text ?? '')),
          meaning: result?.grade?.meaning ?? null,
          errorKinds: result?.grade?.errors.map((error) => error.kind) ?? null,
        }];
      })),
    })),
  };
  const speed = engines.map((engine) => `${engine} ${stats(rows, engine).speedX.toFixed(0)}× real time`).join(', ');
  const markdown = [
    '# Dictation bench', '',
    `- Date: ${raw.date.slice(0, 10)}`,
    `- Judge: Codex (${meta.model})`,
    `- Corpus: ${meta.manifest.corpus ?? `${meta.manifest.clips} Typeless dictations (seed ${meta.manifest.seed}, from ${meta.manifest.pool})`}, 16 kHz opus decoded to WAV; reference = ${meta.reference.kind}${meta.reference.fixed ? ` (${meta.reference.fixed} texts fixed)` : ''}`,
    `- Decode speed on this Mac: ${speed}`, '',
    table('By language mix', Object.entries(groups), engines), '',
    table('By length', buckets, engines), '',
    '### What the correction did (meaning grade against its source, per clip)', '',
    '| Pipeline | Text changed | Better | Worse | Median time per clip |', '|---|---|---|---|---|',
    ...engines.map((engine) => effect(rows, engine)).filter(Boolean), '',
  ].join('\n');
  return { raw, markdown };
}
