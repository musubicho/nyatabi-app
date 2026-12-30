// Builds the gold transcripts for the dictation bench: Codex (gpt-6.3-astra, which takes audio through its exec tool's
// audio helpers) listens to each clip and checks Typeless's final text against it, fixing only wrong words.
// Writes <bench>/gold.json: { <clip id>: { heard, verdict: correct | wrong | unusable, gold, notes } }.
// Usage: node evals/dictation/verify-gold.ts <bench-dir>     (VERIFY_BATCH clips per call, default 10; VERIFY_JOBS, default 4)
// VERIFY_DRAFT=script: the clips are a script read aloud (scenario/manifest.json); Codex edits the script to what was said.
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';

const run = promisify(execFile);
const dir = process.argv[2];
if (!dir) throw new Error('usage: verify-gold.ts <bench-dir>');
const model = process.env.EVAL_MODEL ?? 'gpt-6.3-astra';
const batchSize = Number(process.env.VERIFY_BATCH ?? 10);
const jobs = Number(process.env.VERIFY_JOBS ?? 4);

interface Clip { id: string; ref: string; wav: string; context?: string[] }
interface Verdict { heard: boolean; verdict: 'correct' | 'wrong' | 'unusable'; gold: string; notes: string }

const clips = JSON.parse(readFileSync(join(dir, 'manifest.json'), 'utf8')).clips as Clip[];
const goldPath = join(dir, 'gold.json');
const gold: Record<string, Verdict> = existsSync(goldPath) ? JSON.parse(readFileSync(goldPath, 'utf8')) : {};
const cacheDir = join(dir, 'gold-cache');
mkdirSync(cacheDir, { recursive: true });

const scriptMode = process.env.VERIFY_DRAFT === 'script';
const appInstructions = `You check transcripts of voice dictation against the audio. For each clip below there is a WAV file in the current
directory and the text a dictation app produced. That app polishes its output: it drops fillers (嗯, 啊, 那个), false
starts and repetitions, and fixes punctuation. That polishing is fine.

For each clip:
1. Load the audio into your own context with the audio() helper of your exec tool (or nodeRepl.emitAudio with a
   data:audio/wav;base64 URL built in code). Never print the file or its base64 to the shell or to the conversation.
2. Listen, and decide whether the app's text says what the speaker said. verdict "correct": every word is right
   (polishing allowed). "wrong": some word is wrong, missing or added (a homophone, a wrong English term, a wrong
   number). "unusable": the audio is silent, not speech, or not the speaker dictating.
3. gold: the app's text with only the wrong words fixed, in the same polished style (English terms in English). Equal to
   the app's text when correct; empty when unusable.
4. heard: true only if you actually listened to the audio. If a clip's audio cannot be loaded, set heard false and copy
   the app's text as gold.
Keep the app's text when you are unsure. notes: what you changed and why, in a few words. Return every clip.`;

const scriptInstructions = `You check what a speaker actually said against the script they were reading aloud. For each clip below there
is a WAV file in the current directory, the script line, and the ledger the line is about (its members, the shops and places already
recorded). Readers drift from a script: they add or drop a word, reword a phrase, or correct themselves mid-sentence.

For each clip:
1. Load the audio into your own context with the audio() helper of your exec tool (or nodeRepl.emitAudio with a
   data:audio/wav;base64 URL built in code). Never print the file or its base64 to the shell or to the conversation.
2. Listen, and decide whether the speaker said the script line. verdict "correct": they said it word for word (fillers
   such as 嗯 or 啊 and pauses aside). "wrong": some word was added, dropped or changed, or they corrected themselves.
   "unusable": the audio is silent, not speech, or a different sentence altogether.
3. gold: the script line edited to what the speaker actually said, in the script's style (its punctuation, numbers in
   Chinese characters as the script writes them). Keep a self-correction as spoken (两千四，不对，两千八). Drop fillers and
   stutters. A ledger member or shop the speaker pronounced their own way (razumi said as ri-zu-mi, nuka as ne-ko) keeps
   the script's spelling. Equal to the script line when correct; empty when unusable.
4. heard: true only if you actually listened to the audio. If a clip's audio cannot be loaded, set heard false and copy
   the script line as gold.
Keep the script line when you are unsure. notes: what differs and why, in a few words. Return every clip.`;
const instructions = scriptMode ? scriptInstructions : appInstructions;
const draft = (clip: Clip) => scriptMode
  ? `Script: ${clip.ref}\nLedger: ${clip.context?.[0] ?? ''}`
  : `App text: ${clip.ref.replace(/\s*\n+\s*/g, ' ')}`;

const schema = { type: 'object', additionalProperties: false, required: ['clips'], properties: { clips: { type: 'array', items: {
  type: 'object', additionalProperties: false, required: ['clip', 'heard', 'verdict', 'gold', 'notes'], properties: {
    clip: { type: 'string' }, heard: { type: 'boolean' }, verdict: { type: 'string', enum: ['correct', 'wrong', 'unusable'] },
    gold: { type: 'string' }, notes: { type: 'string' },
  } } } } };

async function verify(batch: Clip[]) {
  const key = createHash('sha256').update(model + instructions + batch.map((clip) => clip.id + clip.ref).join()).digest('hex').slice(0, 16);
  const cached = join(cacheDir, key + '.json');
  if (!existsSync(cached)) {
    // Only this batch's audio is in the working directory Codex can read.
    const work = mkdtempSync(join(tmpdir(), 'dictation-gold-'));
    try {
      for (const clip of batch) {
        await run('ffmpeg', ['-v', 'error', '-y', '-i', clip.wav, '-ar', '16000', '-ac', '1', '-c:a', 'pcm_s16le', join(work, clip.id.slice(0, 8) + '.wav')]);
      }
      writeFileSync(join(work, 'schema.json'), JSON.stringify(schema));
      const prompt = instructions + '\n\n' + batch.map((clip) => `## ${clip.id.slice(0, 8)} (file ${clip.id.slice(0, 8)}.wav)\n${draft(clip)}`).join('\n\n');
      writeFileSync(join(work, 'prompt.txt'), prompt);
      await run('sh', ['-c', `codex exec --ephemeral --skip-git-repo-check -s read-only -m "$1" --output-schema schema.json -o out.json - < prompt.txt > log.txt 2>&1`, 'sh', model],
        { cwd: work, timeout: 20 * 60_000 });
      writeFileSync(cached, readFileSync(join(work, 'out.json'), 'utf8'));
    } finally {
      rmSync(work, { recursive: true, force: true });
    }
  }
  const answer = JSON.parse(readFileSync(cached, 'utf8')).clips as ({ clip: string } & Verdict)[];
  for (const clip of batch) {
    const found = answer.find((entry) => entry.clip === clip.id.slice(0, 8));
    if (found) gold[clip.id] = { heard: found.heard, verdict: found.verdict, gold: found.gold, notes: found.notes };
  }
}

const todo = clips.filter((clip) => !gold[clip.id]?.heard);
const batches: Clip[][] = [];
for (let index = 0; index < todo.length; index += batchSize) batches.push(todo.slice(index, index + batchSize));
let next = 0;
let done = 0;
await Promise.all(Array.from({ length: jobs }, async () => {
  while (next < batches.length) {
    const batch = batches[next++];
    try {
      await verify(batch);
    } catch (error) {
      console.error('batch failed:', String(error).slice(0, 300));
    }
    writeFileSync(goldPath, JSON.stringify(gold, null, 1));
    console.log(`verified ${++done}/${batches.length}`);
  }
}));
const values = Object.values(gold);
const count = (test: (value: Verdict) => boolean) => values.filter(test).length;
console.log(JSON.stringify({ clips: values.length, heard: count((v) => v.heard), correct: count((v) => v.verdict === 'correct'),
  wrong: count((v) => v.verdict === 'wrong'), unusable: count((v) => v.verdict === 'unusable') }));
