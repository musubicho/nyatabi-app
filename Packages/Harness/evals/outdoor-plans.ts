import { askJev, type JevAnswer } from '../src/jev.ts';
import { OUTDOOR_MIN_CONFIDENCE, OUTDOOR_QUESTION, type OutdoorPlan, outdoorState } from '../src/prompts/outdoor.ts';
import { save } from './support.ts';

const KEY = process.env.JEV_API_KEY ?? '';
if (!KEY) throw new Error('Set JEV_API_KEY to run the outdoor plan eval');
const MODEL = process.env.JEV_MODEL ?? 'jev-latest';
const BASE_URL = process.env.JEV_BASE_URL ?? 'https://api.typesafe.ai';
const BATCH = 8;

type Sample = OutdoorPlan & { outdoor: boolean };

const SAMPLES: Sample[] = [
  { title: '古宇利岛', kind: 'sight', place: '古宇利島', outdoor: true },
  { title: '美丽海水族馆', kind: 'sight', place: '沖縄美ら海水族館', outdoor: false },
  { title: 'Snorkeling at Blue Cave', kind: 'activity', place: 'Maeda Point', outdoor: true },
  { title: '国际通逛街', kind: 'shopping', place: '国際通り', outdoor: true },
  { title: 'AEON Mall Rycom', kind: 'shopping', place: 'イオンモール沖縄ライカム', outdoor: false },
  { title: '首里城', kind: 'sight', place: null, outdoor: true },
  { title: '晚饭 · 烤肉', kind: 'food', place: '焼肉 琉球の牛', outdoor: false },
  { title: 'teamLab Planets', kind: 'sight', place: 'teamLab Planets TOKYO', outdoor: false },
  { title: '富士山五合目', kind: 'sight', place: '富士スバルライン五合目', outdoor: true },
  { title: '河口湖骑车', kind: 'activity', place: '河口湖', outdoor: true },
  { title: 'Ghibli Museum', kind: 'sight', place: 'Mitaka', outdoor: false },
  { title: '上野公园赏樱', kind: 'sight', place: '上野恩賜公園', outdoor: true },
  { title: 'Tsukiji outer market breakfast', kind: 'food', place: 'Tsukiji Outer Market', outdoor: true },
  { title: '浅草寺', kind: 'sight', place: '浅草寺', outdoor: true },
  { title: 'Spa day', kind: 'activity', place: 'Oedo Onsen', outdoor: false },
  { title: '西湖环湖', kind: 'sight', place: '西湖', outdoor: true },
  { title: '浙江省博物馆', kind: 'sight', place: '浙江省博物馆孤山馆区', outdoor: false },
  { title: '龙井村喝茶', kind: 'food', place: '龙井村', outdoor: true },
  { title: '看演出《宋城千古情》', kind: 'activity', place: '宋城', outdoor: false },
  { title: 'Chatuchak weekend market', kind: 'shopping', place: 'Chatuchak', outdoor: true },
  { title: 'ICONSIAM', kind: 'shopping', place: 'ICONSIAM', outdoor: false },
  { title: 'Hike to Victoria Peak', kind: 'activity', place: 'The Peak', outdoor: true },
  { title: 'Dim sum lunch', kind: 'food', place: 'Tim Ho Wan', outdoor: false },
  { title: '海边日落', kind: 'sight', place: null, outdoor: true },
];

const raw: { batch: number; state: string; answers: Record<string, JevAnswer>; ms: number }[] = [];
const lines: string[] = [];
const tally = { tp: 0, fp: 0, fn: 0, tn: 0, unsure: 0 };
let tokens = 0;
const latencies: number[] = [];

for (let start = 0; start < SAMPLES.length; start += BATCH) {
  const batch = SAMPLES.slice(start, start + BATCH);
  const state = outdoorState(batch);
  const questions = Object.fromEntries(batch.map((_, index) => [`p${index}`, OUTDOOR_QUESTION]));
  const started = performance.now();
  const answers = await askJev({ fetch, config: { apiKey: KEY, model: MODEL, baseUrl: BASE_URL }, onTokens: (count) => { tokens += count; } },
    state, questions, AbortSignal.timeout(30_000));
  const ms = performance.now() - started;
  latencies.push(ms);
  raw.push({ batch: start / BATCH, state, answers, ms });
  batch.forEach((sample, index) => {
    const answer = answers[`p${index}`];
    const outdoor = answer?.choice === 'outdoor' && (answer.confidence ?? 0) >= OUTDOOR_MIN_CONFIDENCE;
    if (answer?.choice === 'unsure') tally.unsure++;
    const verdict = outdoor === sample.outdoor ? '✓' : outdoor ? '✗FP' : '✗FN';
    if (outdoor && sample.outdoor) tally.tp++;
    else if (outdoor) tally.fp++;
    else if (sample.outdoor) tally.fn++;
    else tally.tn++;
    lines.push(`${verdict} ${sample.title} (${sample.kind}) → ${answer?.choice ?? '-'} ${answer?.confidence?.toFixed(2) ?? ''}`);
  });
}

latencies.sort((a, b) => a - b);
const precision = tally.tp / Math.max(1, tally.tp + tally.fp);
const recall = tally.tp / Math.max(1, tally.tp + tally.fn);
const summary = `date=${new Date().toISOString()}\ncommand: JEV_MODEL=${MODEL} JEV_API_KEY=… node evals/outdoor-plans.ts\n`
  + `model=${MODEL} minConfidence=${OUTDOOR_MIN_CONFIDENCE} batch=${BATCH}\n\n${lines.join('\n')}\n\n`
  + `${JSON.stringify(tally)} outdoor precision ${precision.toFixed(2)} recall ${recall.toFixed(2)}\n`
  + `latency p50 ${latencies[latencies.length >> 1].toFixed(0)}ms max ${latencies.at(-1)!.toFixed(0)}ms; input tokens ${tokens} over ${SAMPLES.length} plans\n`;
console.log(summary);
const dir = `evals/results/${new Date().toISOString().slice(0, 10)}-outdoor-plans/${MODEL}`;
save(`${dir}/summary.md`, summary);
save(`${dir}/raw.json`, raw);
