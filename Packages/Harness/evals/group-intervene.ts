import { readFileSync } from 'node:fs';
import { askJev, type GroupIntent, type GroupMessage, INTERVENTION, interventionQuestions, pickIntent, shouldConsider } from '../src/index.ts';
import { save } from './support.ts';

const JEV = { apiKey: process.env.JEV_API_KEY ?? '', model: process.env.JEV_MODEL ?? 'jev-latest', baseUrl: process.env.JEV_BASE_URL ?? 'https://api.typesafe.ai' };
if (!JEV.apiKey) throw new Error('Set JEV_API_KEY to run the group intervene eval');
const out = process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-group-intervene/raw.json`;

type Expected = GroupIntent | 'none';
interface Line { from: string; text: string; agent?: boolean; card?: GroupMessage['card'] }
interface Case { id: string; lang: 'en' | 'zh' | 'ja' | 'mixed'; expect: Expected; alsoAccept?: Expected[]; earlier?: Line[]; batch: Line[] }

const cases: Case[] = JSON.parse(readFileSync(new URL('./fixtures/group-intervene-cases.json', import.meta.url), 'utf8'));
const now = Date.parse('2026-10-15T12:00:00+09:00');
const participants: Record<string, string> = { Aki: 'P1', Ben: 'P2', Chie: 'P3' };

let sequence = 0;
const toMessage = (line: Line): GroupMessage => {
  sequence += 1;
  const isAgent = line.agent === true;
  return {
    id: String(sequence), senderParticipantId: isAgent ? 'agent' : participants[line.from], senderName: line.from,
    kind: line.card ? 'agentCard' : 'text', body: line.card ? '' : line.text, card: line.card ?? null, createdAt: now - 600_000 + sequence * 1000, isAgent,
  };
};

const gateContext = { agentParticipantId: 'agent', now, lastAgentReplyAt: null, senderEnabled: true, senderCoolingDown: false, hourlyCapReached: false, jevBudgetExhausted: false };
const accepted = (c: Case) => new Set<Expected>([c.expect, ...(c.alsoAccept ?? [])]);

const rows: any[] = [];
let tokens = 0;
for (const c of cases) {
  const earlier = (c.earlier ?? []).map(toMessage);
  const batch = c.batch.map(toMessage);
  const { state, questions } = interventionQuestions(batch, earlier);
  const started = Date.now();
  const answers = await askJev({ fetch, config: JEV, onTokens: n => { tokens += n; } }, state, questions, AbortSignal.timeout(15_000));
  const answer = answers.intent;
  const valid = typeof answer?.choice === 'string' && ['none', 'expense', 'plan', 'nearby', 'question', 'decide'].includes(answer.choice);
  const choice = (valid ? answer.choice : 'none') as Expected;
  const picked = pickIntent(answer);
  const gated = !shouldConsider(batch.at(-1)!, gateContext);
  const afterThreshold: Expected = picked ?? 'none';
  const production: Expected = gated ? 'none' : afterThreshold;
  const ok = accepted(c);
  const row = {
    id: c.id, valid, lang: c.lang, expect: c.expect, alsoAccept: c.alsoAccept ?? [], choice, confidence: answer?.confidence ?? null, afterThreshold, gated, production,
    rawPass: ok.has(choice), thresholdPass: ok.has(afterThreshold), productionPass: ok.has(production), ms: Date.now() - started, answer,
  };
  rows.push(row);
  console.log(`${!valid ? 'INVALID' : row.thresholdPass ? 'PASS' : 'FAIL'} ${c.id}: expected ${c.expect}, got ${choice} (${row.confidence}) → ${afterThreshold}${gated ? ' [gated]' : ''}`);
}

const ratio = (count: number, total: number) => `${count}/${total}${total ? ` (${((count / total) * 100).toFixed(1)}%)` : ''}`;
const invalid = rows.filter(r => !r.valid);
const scored = rows.filter(r => r.valid);
const negatives = scored.filter(r => r.expect === 'none');
const positives = scored.filter(r => r.expect !== 'none');
const intents: Expected[] = ['none', 'expense', 'plan', 'nearby', 'question', 'decide'];
const byIntent = Object.fromEntries(intents.map(intent => {
  const group = scored.filter(r => r.expect === intent);
  return [intent, ratio(group.filter(r => r.thresholdPass).length, group.length)];
}));
const byLang = Object.fromEntries(['en', 'zh', 'ja', 'mixed'].map(lang => {
  const group = scored.filter(r => r.lang === lang);
  return [lang, ratio(group.filter(r => r.thresholdPass).length, group.length)];
}));
const summary = {
  threshold: INTERVENTION.minConfidence,
  invalidAnswers: invalid.map(r => r.id),
  rawAccuracy: ratio(scored.filter(r => r.rawPass).length, scored.length),
  accuracyAtThreshold: ratio(scored.filter(r => r.thresholdPass).length, scored.length),
  accuracyWithGate: ratio(scored.filter(r => r.productionPass).length, scored.length),
  falsePositiveRate: ratio(negatives.filter(r => r.afterThreshold !== 'none').length, negatives.length),
  falsePositiveRateWithGate: ratio(negatives.filter(r => r.production !== 'none').length, negatives.length),
  missed: ratio(positives.filter(r => r.afterThreshold === 'none').length, positives.length),
  wrongIntent: ratio(positives.filter(r => r.afterThreshold !== 'none' && !r.thresholdPass).length, positives.length),
  byIntent, byLang, inputTokens: tokens,
};
console.log(`\n${JSON.stringify(summary, null, 1)}`);
save(out, { date: new Date().toISOString(), model: JEV.model, summary, rows });
