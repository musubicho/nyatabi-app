// Builds the private dictation corpus from Typeless's local history: a seeded, duration-stratified sample of
// completed dictations, each decoded to 16 kHz mono float WAV, with Typeless's final text as the reference.
// Each clip also gets what a context-aware pipeline may use: `context`, the user's previous dictations in the
// 30 minutes before it (Typeless's text, oldest first, at most 5), standing in for the chat so far; and `terms`, the
// dictionary entries (typeless-dictionary.ts) that existed before the clip was spoken.
// Everything it writes stays outside the repo (the speech and text are the user's own).
// Usage: node evals/dictation/make-corpus.ts <bench-dir> [seed]
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { promisify } from 'node:util';

const run = promisify(execFile);
const dir = process.argv[2];
const seed = process.argv[3] ?? 'v1';
if (!dir) throw new Error('usage: make-corpus.ts <bench-dir> [seed]');
const source = process.env.TYPELESS_DB ?? join(homedir(), 'Library/Application Support/Typeless/typeless.db');

// Seconds, and how many clips each bucket gets (300 in all).
const buckets = [
  { name: '1-3s', min: 1, max: 3, take: 40 },
  { name: '3-8s', min: 3, max: 8, take: 90 },
  { name: '8-20s', min: 8, max: 20, take: 110 },
  { name: '20-60s', min: 20, max: 60, take: 60 },
];

interface Row { id: string; duration: number; refined_text: string; audio_local_path: string; created_at: string }
const db = new DatabaseSync(source, { readOnly: true });
const rows = db.prepare(`select id, duration, refined_text, audio_local_path, created_at from history_v2
  where mode = 'voice_transcript' and status = 'completed' and refined_text is not null and trim(refined_text) <> ''
  and audio_local_path is not null and duration >= 1 and duration < 60`).all() as unknown as Row[];
db.close();

// Oldest first, for the context lookups.
const timeline = [...rows].sort((a, b) => a.created_at.localeCompare(b.created_at));
const contextWindow = 30 * 60_000;
function context(row: Row): string[] {
  const at = Date.parse(row.created_at);
  return timeline.filter((other) => other.id !== row.id && Date.parse(other.created_at) < at && at - Date.parse(other.created_at) <= contextWindow)
    .slice(-5).map((other) => other.refined_text);
}
const dictionaryPath = join(dir, 'dictionary.json');
const dictionary = existsSync(dictionaryPath)
  ? (JSON.parse(readFileSync(dictionaryPath, 'utf8')) as { term: string; createdAt: string }[]) : [];
const terms = (row: Row) => dictionary.filter((entry) => entry.createdAt < row.created_at).map((entry) => entry.term);

const rank = (id: string) => createHash('sha256').update(seed + ':' + id).digest('hex');
// Typeless keeps adding dictations; a rebuild keeps the clips an existing manifest already picked.
const manifestPath = join(dir, 'manifest.json');
const kept = existsSync(manifestPath) ? new Set((JSON.parse(readFileSync(manifestPath, 'utf8')).clips as { id: string }[]).map((clip) => clip.id)) : undefined;
const clips = buckets.flatMap((bucket) => rows
  .filter((row) => !kept || kept.has(row.id))
  .filter((row) => row.duration >= bucket.min && row.duration < bucket.max && existsSync(row.audio_local_path))
  .sort((a, b) => rank(a.id).localeCompare(rank(b.id)))
  .slice(0, bucket.take)
  .map((row) => ({
    id: row.id,
    duration: row.duration,
    bucket: bucket.name,
    // A Latin word of two or more letters: the speaker switched to English (terms, product names).
    codeSwitched: /[A-Za-z]{2,}/.test(row.refined_text),
    createdAt: row.created_at,
    ref: row.refined_text,
    context: context(row),
    terms: terms(row),
    audio: row.audio_local_path,
    wav: join(dir, 'wav', row.id + '.wav'),
  })));

mkdirSync(join(dir, 'wav'), { recursive: true });
let next = 0;
async function worker() {
  while (next < clips.length) {
    const clip = clips[next++];
    if (existsSync(clip.wav)) continue;
    await run('ffmpeg', ['-v', 'error', '-y', '-i', clip.audio, '-ac', '1', '-ar', '16000', '-c:a', 'pcm_f32le', clip.wav]);
  }
}
await Promise.all(Array.from({ length: 8 }, worker));

writeFileSync(manifestPath, JSON.stringify({ source: 'typeless history_v2', seed, pool: rows.length, clips }, null, 1));
console.log(`${clips.length} clips from ${rows.length} → ${join(dir, 'manifest.json')}`);
