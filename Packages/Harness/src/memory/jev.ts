import type { MemoryLifetime, MemorySource, MemorySubjectHit } from '../ports.ts';
import { FEATURES, type Feature } from './catalog.ts';

export interface JevConfig {
  apiKey: string;
  model: string;
  baseUrl: string;
}

type Question = { type: 'noul'; instructions: string } | { type: 'choice'; instructions: string; criteria: Record<string, string> };
type Answer = { type: string; noul?: number; choice?: string; confidence?: number };

export class JevError extends Error {
  readonly status: number;

  constructor(status: number, detail: string) {
    super(`jev ${status}: ${detail.slice(0, 300)}`);
    this.status = status;
  }

  get retryable(): boolean {
    return this.status === 429 || this.status >= 500;
  }
}

export const JEV_LIMITS = { min: 0.7, metaMin: 0.3, routeTimeoutMs: 800, timeoutMs: 15_000 };

export interface JevCall {
  fetch: typeof globalThis.fetch;
  config: JevConfig;
  onTokens(tokens: number): void | Promise<void>;
}

async function ask(call: JevCall, state: string, questions: Record<string, Question>, signal: AbortSignal): Promise<Record<string, Answer>> {
  const response = await call.fetch(`${call.config.baseUrl.replace(/\/$/, '')}/v1/systemone`, {
    method: 'POST',
    headers: { authorization: `Bearer ${call.config.apiKey}`, 'content-type': 'application/json' },
    body: JSON.stringify({ model: call.config.model, state, questions }),
    signal,
  });
  const text = await response.text();
  if (!response.ok) throw new JevError(response.status, text);
  const body = JSON.parse(text) as { answers: Record<string, Answer>; usage?: { input_tokens?: number } };
  await call.onTokens(body.usage?.input_tokens ?? 0);
  return body.answers;
}

const yes = (answer: Answer | undefined) => (answer?.noul ?? 0) >= JEV_LIMITS.min;
// Source and lifetime are asked only for facts that already passed JEV_LIMITS.min, and their choices split across up to seven options,
// so the top option is taken at a lower bar; measured in evals/results/2026-10-01-memory-v2.
const picked = (answer: Answer | undefined) =>
  answer?.choice && answer.choice !== 'unknown' && (answer.confidence ?? 0) >= JEV_LIMITS.metaMin ? answer.choice : null;

export interface JevMessage {
  text: string;
  assistantText: string;
  participants: { id: string; name: string }[];
}

export function jevState(message: JevMessage): string {
  return [
    ...(message.participants.length ? [`Participants in this ledger: ${message.participants.map(p => p.name).join(', ')}`] : []),
    ...(message.assistantText ? [`Assistant said: ${message.assistantText}`] : []),
    `User said: ${message.text}`,
  ].join('\n');
}

const ON_DEMAND = FEATURES.filter(f => !f.resident);
const key = (text: string) => text.replace(/[^a-z0-9]/gi, '_');

export interface Routing {
  touched: string[];
  subjects: MemorySubjectHit[];
}

const SELF_FACTS = [
  'The user says what they eat or cannot eat, or names a food allergy of their own',
  'The user mentions a health or mobility condition of their own',
  'The user says how they like to travel, stay, get around, spend or plan',
  'The user says how the assistant should reply to them',
  'The user picks or rejects an option for a reason that shows what they like',
];
const SELF_RETRACTS = [
  'The user says something about themselves has changed or no longer applies',
  'The user asks the assistant to forget something about them',
];

export function routeQuestions(message: JevMessage): Record<string, Question> {
  const questions: Record<string, Question> = {};
  for (const f of ON_DEMAND) {
    questions[`touch_${key(f.key)}`] = { type: 'noul', instructions: `The user's message is about ${f.trigger ?? f.about}` };
  }
  SELF_FACTS.forEach((instructions, i) => { questions[`fact_self${i}`] = { type: 'noul', instructions }; });
  SELF_RETRACTS.forEach((instructions, i) => { questions[`retract_self${i}`] = { type: 'noul', instructions }; });
  message.participants.forEach((p, i) => {
    questions[`fact_p${i}`] = { type: 'noul', instructions:
      `The message names ${p.name} explicitly and states a diet, allergy, health or mobility fact about ${p.name}; a group that does not name ${p.name} does not count` };
    questions[`retract_p${i}`] = { type: 'noul', instructions:
      `The message names ${p.name} explicitly and says something said about ${p.name} before is no longer true` };
  });
  return questions;
}

export async function route(call: JevCall, message: JevMessage, signal: AbortSignal): Promise<Routing> {
  const answers = await ask(call, jevState(message), routeQuestions(message), signal);
  const subjects: MemorySubjectHit[] = [];
  const any = (prefix: string) => Object.keys(answers).some(k => (k === prefix || new RegExp(`^${prefix}\\d+$`).test(k)) && yes(answers[k]));
  const hit = (participantId: string | null, suffix: string) => {
    const fact = any(`fact_${suffix}`);
    const retract = any(`retract_${suffix}`);
    if (fact || retract) subjects.push({ participantId, fact, retract });
  };
  hit(null, 'self');
  message.participants.forEach((p, i) => hit(p.id, `p${i}`));
  return { touched: ON_DEMAND.filter(f => yes(answers[`touch_${key(f.key)}`])).map(f => f.key), subjects };
}

export interface Classified {
  participantId: string | null;
  feature: string;
  source: MemorySource;
  lifetime: MemoryLifetime;
  recentDays: number | null;
}

const LIFETIMES: Record<string, [MemoryLifetime, number | null]> = {
  long: ['long', null], trip: ['trip', null], recent_7: ['recent', 7], recent_30: ['recent', 30], recent_90: ['recent', 90],
};

export async function classify(call: JevCall, message: JevMessage, subjects: MemorySubjectHit[], signal: AbortSignal): Promise<Classified[]> {
  const who = (participantId: string | null) =>
    participantId === null ? null : message.participants.find(p => p.id === participantId)?.name ?? null;
  const targets = subjects.filter(s => s.fact).flatMap((s, i) => {
    const name = who(s.participantId);
    if (s.participantId !== null && name === null) return [];
    return FEATURES.filter(f => s.participantId === null || f.participants).map(f => ({ id: `s${i}_${key(f.key)}`, subject: s, name, feature: f }));
  });
  if (!targets.length) return [];
  const state = jevState(message);
  const factQuestion = (name: string | null, f: Feature): Question => ({
    type: 'noul',
    instructions: name === null
      ? `The message tells, directly or through a choice, something about the user: ${f.about}`
      : `The message names ${name} explicitly and states something about ${name}: ${f.about}; a group that does not name ${name} does not count`,
  });
  const facts = await ask(call, state, Object.fromEntries(targets.map(t => [t.id, factQuestion(t.name, t.feature)])), signal);
  const hits = targets.filter(t => yes(facts[t.id]));
  if (!hits.length) return [];
  const meta: Record<string, Question> = {};
  for (const t of hits) {
    const about = `${t.name ?? 'the user'}: ${t.feature.about}`;
    meta[`${t.id}__source`] = { type: 'choice', instructions: `How the user conveyed this about ${about}`, criteria: {
      stated: 'Said it directly', inferred: 'Implied by a choice or reaction, not said directly', unknown: 'Cannot tell' } };
    meta[`${t.id}__lifetime`] = { type: 'choice', instructions: `How long this will hold about ${about}`, criteria: {
      long: 'A lasting trait, habit, allergy or condition; the default when no time frame is given',
      trip: 'Only for this particular trip',
      recent_7: 'A temporary condition for about a week',
      recent_30: 'A temporary condition for a few weeks, about a month',
      recent_90: 'A temporary condition for a few months',
      one_off: 'Only this moment or a single occasion; not worth remembering',
      unknown: 'Cannot tell' } };
  }
  const answers = await ask(call, state, meta, signal);
  return hits.flatMap(t => {
    const source = picked(answers[`${t.id}__source`]) as MemorySource | null;
    const lifetime = LIFETIMES[picked(answers[`${t.id}__lifetime`]) ?? ''];
    if (!source || !lifetime || (t.feature.statedOnly && source !== 'stated')) return [];
    return [{ participantId: t.subject.participantId, feature: t.feature.key, source, lifetime: lifetime[0], recentDays: lifetime[1] }];
  });
}
