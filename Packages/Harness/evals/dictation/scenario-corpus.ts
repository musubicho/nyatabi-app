// Builds the bookkeeping-scenario corpus: the scripted sentences in scenario/scripts.json, read aloud by the user
// through Typeless (one dictation per sentence), matched back to the script by text. The script is the reference;
// each clip's vocabulary is its ledger (members, recorded merchants, places), its context the ledger plus the three
// sentences before it. Recordings stay in the private bench dir.
// Usage: node evals/dictation/scenario-corpus.ts <bench-dir> <recorded-after ISO time>
import { execFile } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { distance, tokens } from './metrics.ts';

const run = promisify(execFile);
const here = dirname(fileURLToPath(import.meta.url));
const [bench, after] = process.argv.slice(2);
if (!after) throw new Error('usage: scenario-corpus.ts <bench-dir> <recorded-after ISO time>');
const dir = join(bench, 'scenario');
const source = process.env.TYPELESS_DB ?? join(homedir(), 'Library/Application Support/Typeless/typeless.db');

interface Script { id: string; ledger: string; text: string }
interface Ledger { name: string; currency: string; me: string; members: string[]; merchants: string[]; places: string[] }
const scripts = JSON.parse(readFileSync(join(here, 'scenario/scripts.json'), 'utf8')) as Script[];
const ledgers = JSON.parse(readFileSync(join(here, 'scenario/ledgers.json'), 'utf8')) as Record<string, Ledger>;

const db = new DatabaseSync(source, { readOnly: true });
const rows = db.prepare(`select id, created_at, duration, refined_text, audio_local_path from history_v2
  where created_at > ? and audio_local_path is not null and refined_text is not null order by created_at`).all(after) as
  { id: string; created_at: string; duration: number; refined_text: string; audio_local_path: string }[];
db.close();

// Each dictation goes to the script line it reads closest to; a later take of the same line replaces an earlier one.
const takes = new Map<string, (typeof rows)[number]>();
for (const row of rows) {
  let best: { script: Script; ratio: number } | undefined;
  for (const script of scripts) {
    const want = tokens(script.text);
    const ratio = distance(want, tokens(row.refined_text)) / Math.max(want.length, 1);
    if (!best || ratio < best.ratio) best = { script, ratio };
  }
  if (best && best.ratio <= 0.6) takes.set(best.script.id, row);
}

mkdirSync(join(dir, 'wav'), { recursive: true });
const clips = [];
for (const [index, script] of scripts.entries()) {
  const take = takes.get(script.id);
  if (!take || !existsSync(take.audio_local_path)) continue;
  const wav = join(dir, 'wav', script.id + '.wav');
  await run('ffmpeg', ['-v', 'error', '-y', '-i', take.audio_local_path, '-ac', '1', '-ar', '16000', '-c:a', 'pcm_f32le', wav]);
  const ledger = ledgers[script.ledger];
  const earlier = scripts.slice(0, index).filter((other) => other.ledger === script.ledger).slice(-3).map((other) => other.text);
  clips.push({
    id: script.id,
    duration: take.duration,
    bucket: script.ledger,
    codeSwitched: /[A-Za-z]{2,}/.test(script.text),
    ref: script.text,
    typeless: take.refined_text,
    context: [`Ledger ${ledger.name} (${ledger.currency}); members: ${ledger.members.join(', ')}; recorded: ${ledger.merchants.join(', ')}; places: ${ledger.places.join(', ')}`, ...earlier],
    // Names, not records: "道頓堀 たこ焼き" gives 道頓堀 and たこ焼き, "大阪周游卡 ×3" gives 大阪周游卡.
    terms: [...new Set([...ledger.members, ...[...ledger.merchants, ...ledger.places].flatMap((name) => name.split(/\s+/))
      .filter((part) => part && !/^×?\d/.test(part))])],
    members: ledger.members,
    wav,
  });
}
writeFileSync(join(dir, 'manifest.json'), JSON.stringify({ source: 'scenario scripts read through Typeless', seed: 'scenario', pool: rows.length,
  corpus: `${clips.length} bookkeeping script lines read aloud through Typeless (from ${rows.length} dictations)`,
  reference: 'the script line, edited by Codex (gpt-6.3-astra, listening) to what was actually said', clips }, null, 1));
const missing = scripts.filter((script) => !takes.has(script.id)).map((script) => script.id);
console.log(`${clips.length}/${scripts.length} lines recorded (${rows.length} dictations since ${after})${missing.length ? '; missing ' + missing.join(' ') : ''}`);
