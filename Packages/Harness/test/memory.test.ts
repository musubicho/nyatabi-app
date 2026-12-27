import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { ModelConfig } from '../src/configuration.ts';
import { aboutUser, ledgerMemorySection, type MemoryView, recallMiddleware } from '../src/memory/inject.ts';
import { createRelayStream, relaySnapshot } from '../src/agent/relay.ts';
import type { JevCall } from '../src/jev.ts';
import { memoryText } from '../src/memory/context.ts';
import { classify, route } from '../src/memory/jev.ts';
import { parseOps } from '../src/memory/operator.ts';
import type { LedgerReader, Memory, MemoryJob } from '../src/ports.ts';
import { type HarnessHost, processMemoryJobs, runTurn } from '../src/turn.ts';
import { MemoryStore } from './support/memoryStore.ts';

const NOW = 1_790_600_000_000;
const DAY = 86_400_000;

type Answers = Record<string, number | string>;
function jevFetch(rounds: ((questions: Record<string, any>) => Answers)[], log: Record<string, any>[] = []): typeof fetch {
  return (async (_url: string, init?: RequestInit) => {
    const body = JSON.parse(String(init?.body));
    log.push(body);
    const answer = rounds.shift();
    if (!answer) throw new Error('unexpected jev call');
    const values = answer(body.questions);
    const answers = Object.fromEntries(Object.entries(body.questions).map(([key, q]: [string, any]) => {
      const value = values[key];
      return [key, q.type === 'noul' ? { type: 'noul', noul: typeof value === 'number' ? value : 0 }
        : { type: 'choice', choice: value ?? 'unknown', confidence: value ? 0.95 : 0.5 }];
    }));
    return new Response(JSON.stringify({ model: 'jev-1.13.0', answers, usage: { input_tokens: 400 } }));
  }) as typeof fetch;
}
const call = (fetch: typeof globalThis.fetch, tokens: number[] = []): JevCall =>
  ({ fetch, config: { apiKey: 'k', model: 'jev-latest', baseUrl: 'https://jev.invalid' }, onTokens: t => { tokens.push(t); } });

const participants = [{ id: 'P2', name: 'Alice' }, { id: 'P3', name: 'Bob' }];
const memory = (over: Partial<Memory>): Memory => ({
  id: 'm', version: 1, subjectParticipantId: null, ledgerId: null, feature: 'diet.avoid', lifetime: 'long', source: 'stated', observations: 1,
  expiresAt: null, text: '不吃香菜', deleted: false, sourceSessionId: 'S0', ...over,
});

test('route asks one call for touched features and who the message is about', async () => {
  const log: Record<string, any>[] = [];
  const routing = await route(call(jevFetch([() => ({ touch_travel_pace: 0.93, touch_diet_taste: 0.55, fact_self0: 0.97, fact_p0: 0.95, fact_p1: 0.03 })], log)),
    { text: '我不吃牛肉，Alice 也是。还有别排太早的行程', assistantText: '推荐牛角', participants }, AbortSignal.timeout(1000));
  assert.deepEqual(routing.touched, ['travel.pace']);
  assert.deepEqual(routing.subjects, [{ participantId: null, fact: true, retract: false }, { participantId: 'P2', fact: true, retract: false }]);
  assert.equal(log[0].state, 'Participants in this ledger: Alice, Bob\nAssistant said: 推荐牛角\nUser said: 我不吃牛肉，Alice 也是。还有别排太早的行程');
  assert.match(log[0].questions.fact_p0.instructions, /names Alice explicitly/);
});

test('classify keeps stated diet facts, drops inferred ones for stated-only features and one-off moments', async () => {
  const fetch = jevFetch([
    () => ({ s0_diet_avoid: 0.96, s0_travel_pace: 0.97, s0_travel_budget: 0.9, s1_diet_avoid: 0.93, s1_diet_restriction: 0.8 }),
    () => ({
      s0_diet_avoid__source: 'stated', s0_diet_avoid__lifetime: 'long', s0_travel_pace__source: 'stated', s0_travel_pace__lifetime: 'trip',
      s0_travel_budget__source: 'stated', s0_travel_budget__lifetime: 'one_off', s1_diet_avoid__source: 'stated', s1_diet_avoid__lifetime: 'long',
      s1_diet_restriction__source: 'inferred', s1_diet_restriction__lifetime: 'long',
    }),
  ]);
  const routed = await classify(call(fetch), { text: 'x', assistantText: '', participants },
    [{ participantId: null, fact: true, retract: false }, { participantId: 'P2', fact: true, retract: false }], AbortSignal.timeout(1000));
  assert.deepEqual(routed.map(r => [r.participantId, r.feature, r.source, r.lifetime]), [
    [null, 'diet.avoid', 'stated', 'long'], [null, 'travel.pace', 'stated', 'trip'], ['P2', 'diet.avoid', 'stated', 'long'],
  ]);
});

test('classify asks about the speaker as the user and still names other participants', async () => {
  const log: Record<string, any>[] = [];
  const fetch = jevFetch([() => ({}), () => ({})], log);
  await classify(call(fetch), { text: 'x', assistantText: '', participants, speakerId: 'P2' },
    [{ participantId: 'P2', fact: true, retract: false }, { participantId: 'P3', fact: true, retract: false }], AbortSignal.timeout(1000));
  assert.match(log[0].state, /The user is Alice/);
  assert.match(log[0].questions.s0_diet_avoid.instructions, /something about the user/);
  assert.match(log[0].questions.s1_diet_avoid.instructions, /names Bob explicitly/);
});

const job: MemoryJob = {
  runId: 'R1', ledgerId: 'L1', text: '我不吃牛肉，Alice 也是。还有别排太早的行程。最近膝盖不好', assistantText: '', sentAt: NOW, participants,
  subjects: [{ participantId: null, fact: true, retract: false }, { participantId: 'P2', fact: true, retract: false }],
};
const routed = [
  { participantId: null, feature: 'diet.avoid', source: 'stated' as const, lifetime: 'long' as const, recentDays: null },
  { participantId: null, feature: 'travel.pace', source: 'stated' as const, lifetime: 'trip' as const, recentDays: null },
  { participantId: null, feature: 'profile.health', source: 'stated' as const, lifetime: 'recent' as const, recentDays: 30 },
  { participantId: 'P2', feature: 'diet.avoid', source: 'stated' as const, lifetime: 'long' as const, recentDays: null },
];

test('parseOps places each memory by subject and lifetime and takes source and lifetime from Jev', () => {
  const ops = parseOps(JSON.stringify({ ops: [
    { op: 'add', subject: 'self', feature: 'diet.avoid', text: '不吃牛肉', evidence: '我不吃牛肉' },
    { op: 'add', subject: 'self', feature: 'travel.pace', text: '这次行程不要排太早', evidence: '别排太早的行程' },
    { op: 'add', subject: 'self', feature: 'profile.health', text: '膝盖不好', evidence: '最近膝盖不好' },
    { op: 'add', subject: 'P2', feature: 'diet.avoid', text: '不吃牛肉', evidence: 'Alice 也是' },
  ] }), job, routed, []);
  assert.deepEqual(ops.map(o => o.op === 'add' && [o.subjectParticipantId, o.ledgerId, o.lifetime, o.expiresAt]), [
    [null, null, 'long', null], [null, 'L1', 'trip', null], [null, null, 'recent', NOW + 30 * DAY], ['P2', 'L1', 'long', null],
  ]);
});

test('parseOps drops only the ops with evidence the user never wrote, facts Jev did not route or unknown ids', () => {
  const ops = (value: unknown[]) => parseOps(JSON.stringify({ ops: value }), job, routed, [memory({ id: 'm7' })]);
  assert.deepEqual(ops([
    { op: 'add', subject: 'self', feature: 'diet.avoid', text: '不吃牛肉', evidence: '我不吃猪肉' },
    { op: 'add', subject: 'self', feature: 'diet.allergy', text: '花生过敏', evidence: '我不吃牛肉' },
    { op: 'delete', id: 'm9', evidence: '我不吃牛肉' },
    { op: 'update', id: 'm7', text: '不吃香菜和牛肉', evidence: '我不吃牛肉' },
    { op: 'delete', id: 'm7', evidence: '我不吃牛肉' },
  ]), [{ op: 'update', id: 'm7', text: '不吃香菜和牛肉', evidence: '我不吃牛肉', source: 'stated' }]);
  assert.throws(() => parseOps('not json', job, routed, []));
});

test('parseOps drops a trip memory said in the home chat, which has no trip to hold it', () => {
  const home = { ...job, ledgerId: null };
  assert.deepEqual(parseOps(JSON.stringify({ ops: [{ op: 'add', subject: 'self', feature: 'travel.pace', text: '不要排太早', evidence: '别排太早的行程' }] }),
    home, routed, []), []);
});

const view = (records: Memory[], touched: string[] = []): MemoryView => ({ records, touched, participants, now: NOW });

test('about_user holds resident memories that are stated or seen twice, not expired, and not from this session', () => {
  const lines = aboutUser(view([
    memory({ id: 'a', text: '不吃香菜' }),
    memory({ id: 'b', feature: 'style.reply', source: 'inferred', observations: 1, text: '喜欢简短' }),
    memory({ id: 'c', feature: 'style.reply', source: 'inferred', observations: 2, text: '回复简短' }),
    memory({ id: 'd', feature: 'profile.health', lifetime: 'recent', expiresAt: NOW - 1, text: '膝盖不好' }),
    memory({ id: 'e', sourceSessionId: 'S1', text: '不吃牛肉' }),
    memory({ id: 'f', feature: 'travel.lodging', text: '喜欢安静' }),
    memory({ id: 'g', subjectParticipantId: 'P2', ledgerId: 'L1', text: '吃素' }),
  ]), 'S1');
  assert.deepEqual(lines, ['- 不吃香菜 [diet.avoid]', '- 回复简短 [style.reply] (inferred)']);
});

test('the ledger memory section lists this trip and the people in the ledger', () => {
  const text = ledgerMemorySection(view([
    memory({ id: 'a', ledgerId: 'L1', feature: 'travel.pace', lifetime: 'trip', text: '这次不要排太早' }),
    memory({ id: 'b', subjectParticipantId: 'P2', ledgerId: 'L1', text: '不吃牛肉' }),
    memory({ id: 'c', subjectParticipantId: 'P9', ledgerId: 'L1', text: '已删除的人' }),
  ]), 'S1');
  assert.equal(text, '<memory>\n- me, this trip: 这次不要排太早 [travel.pace]\n- Alice: 不吃牛肉 [diet.avoid]\n</memory>');
});

test('recall injects an on-demand memory only when Jev says the message touches it, once per version, and revokes it later', async () => {
  const lodging = memory({ id: 'm10', feature: 'travel.lodging', source: 'inferred', observations: 2, text: '喜欢安静的住处' });
  const assembly = (previous: any[] = []) => ({ sessionId: 'S1', isNewSession: false, isAfterTools: false, conversationId: 'C1', userMessageId: 'U',
    previousContributions: previous, history: [] });
  assert.deepEqual(await recallMiddleware(view([lodging], ['travel.pace'])).collect(assembly()), []);
  const [first] = await recallMiddleware(view([lodging], ['travel.lodging'])).collect(assembly());
  assert.equal(first.content[0].type === 'text' && first.content[0].text, '<memory_recall feature="travel.lodging" source="inferred">喜欢安静的住处</memory_recall>');
  const sent = { ...first, id: `memory:${first.id}` };
  assert.deepEqual(await recallMiddleware(view([lodging], ['travel.lodging'])).collect(assembly([sent])), []);
  const [revoked] = await recallMiddleware(view([{ ...lodging, version: 2, deleted: true }])).collect(assembly([sent]));
  assert.equal(revoked.content[0].type === 'text' && revoked.content[0].text, '<memory_recall feature="travel.lodging" revoked="true">No longer applies: 喜欢安静的住处</memory_recall>');
});

const model: ModelConfig = {
  id: 'fixture', name: 'fixture', provider: 'openai', api: 'openai-completions', baseUrl: 'https://fixture.invalid/v1',
  reasoning: false, input: ['text'], contextWindow: 4096, maxTokens: 256, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};
const env = { now: NOW, locale: 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' };
const reader: LedgerReader = {
  ledgerFacts: async () => ({
    ledger: { id: 'L1', name: '京都 5 日', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null, startsOn: null, endsOn: null },
    exchangeRates: [], places: [], expenses: [], transfers: [], plans: [],
    participants: [{ id: 'P1', name: '小林', deletedAt: null }, { id: 'P2', name: 'Alice', deletedAt: null }, { id: 'P3', name: 'Bob', deletedAt: null }],
    members: [{ participantId: 'P1', actorId: 'A1' }],
  }),
  activeLedgers: async () => [], ledger: async () => null, profile: async () => null,
  conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
  chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
};
const say = (text: string) => new Response(
  `data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, delta: { content: text }, finish_reason: null }] })}\n\n`
  + `data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, delta: {}, finish_reason: 'stop' }] })}\n\ndata: [DONE]\n\n`,
  { headers: { 'content-type': 'text/event-stream' } });

function memoryHost(store: MemoryStore, jev: ((q: Record<string, any>) => Answers)[], replies: Response[], requests: any[] = [], usage: any[] = [],
  events: any[] = []): HarnessHost {
  const jevAnswer = jevFetch(jev);
  return {
    store, reader, emit: event => { events.push(event); }, usage: record => { usage.push(record); },
    fetch: async (url, init) => {
      if (String(url).includes('jev.invalid')) return jevAnswer(url, init);
      requests.push(JSON.parse(String(init?.body)));
      const reply = replies.shift();
      if (!reply) throw new Error('unexpected model request');
      return reply;
    },
  };
}
const jev = { apiKey: 'k', model: 'jev-latest', baseUrl: 'https://jev.invalid' };

test('a turn puts resident memories in user_context, recalls a touched one before the message, and queues a job for what to remember', async () => {
  const store = new MemoryStore('C1');
  store.ledgerId = 'L1';
  store.memoryRows.push(
    memory({ id: 'm7', text: '不吃香菜' }),
    memory({ id: 'm9', feature: 'diet.taste', text: '很能吃辣' }),
    memory({ id: 'm13', subjectParticipantId: 'P2', ledgerId: 'L1', text: '不吃牛肉' }),
  );
  store.begin('R1', '晚饭想吃烤肉，我不吃猪肉');
  const requests: any[] = [];
  const usage: any[] = [];
  const events: any[] = [];
  let queued = 0;
  const host = { ...memoryHost(store, [() => ({ touch_diet_taste: 0.91, fact_self0: 0.9 })], [say('好')], requests, usage, events), memoryQueued: () => { queued++; } };
  const turn = runTurn(host,
    { runId: 'R1', conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, model, apiKey: 'k', env, recover: false, memory: { jev } });
  assert.deepEqual(await turn.result, { status: 'complete' });
  const texts = requests[0].messages.map((m: any) => (typeof m.content === 'string' ? m.content : m.content.map((b: any) => b.text).join('')));
  assert.match(texts[1], /<about_user>\n- 不吃香菜 \[diet\.avoid\]\n<\/about_user>/);
  assert.match(texts.join('\n'), /<memory>\n- Alice: 不吃牛肉 \[diet\.avoid\]\n<\/memory>/);
  assert.match(texts.join('\n'), /<memory_recall feature="diet.taste">很能吃辣<\/memory_recall>/);
  assert.deepEqual(store.jobs.map(j => [j.runId, j.text, j.subjects]), [['R1', '晚饭想吃烤肉，我不吃猪肉', [{ participantId: null, fact: true, retract: false }]]]);
  assert.deepEqual(usage.map(u => [u.kind, u.usage.input]).filter(([kind]) => kind === 'jev'), [['jev', 400]]);
  assert.equal(queued, 1);
  assert.deepEqual(events.find(e => e.type === 'memory_used').memories.map((m: any) => [m.id, m.resident, m.subject]),
    [['m7', true, null], ['m9', false, null], ['m13', true, 'Alice']]);
});

test('a failing Jev call leaves the turn running with resident memory only', async () => {
  const store = new MemoryStore('C1');
  store.memoryRows.push(memory({ id: 'm7' }));
  store.begin('R1', '你好');
  const requests: any[] = [];
  const errors: unknown[] = [];
  const host = { ...memoryHost(store, [], [say('好')], requests), memoryError: (error: unknown) => { errors.push(error); } };
  const turn = runTurn(host, { runId: 'R1', conversationId: 'C1', scope: { kind: 'home', ledgerId: null, defaultTargetId: null }, model, apiKey: 'k', env,
    recover: false, memory: { jev } });
  assert.deepEqual(await turn.result, { status: 'complete' });
  assert.equal(errors.length, 1);
  assert.match(JSON.stringify(requests[0].messages), /不吃香菜/);
  assert.deepEqual(store.jobs, []);
});

test('processMemoryJobs classifies with Jev, asks the operator with every memory of the people it is about, and fails output that is not JSON', async () => {
  const store = new MemoryStore('C1');
  store.memoryRows.push(memory({ id: 'm7', text: '不吃香菜' }));
  store.jobs.push({ ...job, runId: 'J1', text: '我不吃牛肉', subjects: [{ participantId: null, fact: true, retract: false }] },
    { ...job, runId: 'J2', text: '其实我现在吃香菜了', subjects: [{ participantId: null, fact: false, retract: true }] });
  const requests: any[] = [];
  const usage: any[] = [];
  const host = memoryHost(store, [
    () => ({ s0_diet_avoid: 0.96 }), () => ({ s0_diet_avoid__source: 'stated', s0_diet_avoid__lifetime: 'long' }),
  ], [
    say('{"ops":[{"op":"add","subject":"self","feature":"diet.avoid","text":"不吃牛肉","evidence":"我不吃牛肉"}]}'),
    say('不是 JSON'),
  ], requests, usage);
  const committed: string[] = [];
  await processMemoryJobs({ ...host, memoryCommitted: runId => { committed.push(runId); } }, { model, apiKey: 'k', env, jev });
  assert.deepEqual(committed, ['J1']);
  assert.deepEqual(store.completed, [{ runId: 'J1', ops: [{ op: 'add', subjectParticipantId: null, ledgerId: null, feature: 'diet.avoid', lifetime: 'long',
    source: 'stated', expiresAt: null, text: '不吃牛肉', evidence: '我不吃牛肉' }] }]);
  assert.deepEqual(store.failed.map(f => f.runId), ['J2']);
  const last = requests[1].messages.at(-1).content;
  const input = JSON.parse(typeof last === 'string' ? last : last.map((b: any) => b.text).join(''));
  assert.deepEqual([input.retracting, input.existing.map((m: any) => m.id)], [['self'], ['m7']]);
  assert.deepEqual(usage.map(u => u.kind), ['jev', 'jev', 'memory', 'memory']);
});

test('a memory job relayed from the phone asks the model as memory work, which the relay never charges points for', async () => {
  const store = new MemoryStore('C1');
  store.jobs.push({ ...job, runId: 'J1', text: '我不吃牛肉', subjects: [{ participantId: null, fact: true, retract: false }] });
  const kinds: string[] = [];
  const host = memoryHost(store, [() => ({ s0_diet_avoid: 0.96 }), () => ({ s0_diet_avoid__source: 'stated', s0_diet_avoid__lifetime: 'long' })], []);
  const usage = { input: 1, output: 1, cacheRead: 0, cacheWrite: 0, totalTokens: 2, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } };
  const reply = { role: 'assistant', api: 'openai-completions', provider: 'openai', model: 'fixture', usage, timestamp: 1, stopReason: 'stop',
    content: [{ type: 'text', text: '{"ops":[{"op":"add","subject":"self","feature":"diet.avoid","text":"不吃牛肉","evidence":"我不吃牛肉"}]}' }] };
  host.stream = kind => {
    kinds.push(kind);
    return createRelayStream({ url: 'https://relay.invalid', token: 't', runId: 'J1', conversationId: 'J1', turnId: 'J1', timeZone: 'UTC' },
      async () => new Response(relaySnapshot(reply as never, true)
        .map(event => `data: ${JSON.stringify(event)}\n`).join('')), kind);
  };
  await processMemoryJobs(host, { model, apiKey: 'cloud', env, jev });
  assert.deepEqual(kinds, ['memory']);
  assert.equal(store.completed.length, 1);
});

test('processMemoryJobs skips jobs once the memory quota is used up', async () => {
  const store = new MemoryStore('C1');
  store.jobs.push({ ...job, runId: 'J1' });
  await processMemoryJobs(memoryHost(store, [], []), { model, apiKey: 'k', env, jev }, { allowed: async () => false });
  assert.deepEqual(store.skipped, ['J1']);
});

test('memory reads what the user wrote, not the attachments they shared', () => {
  const message = { role: 'user', content: [
    { type: 'image', data: 'x', mimeType: 'image/png' },
    { type: 'text', text: 'Return flight, two of us' },
    { type: 'text', text: '<attachment>\nShared page: Vegan ramen blog\n---\nI am vegetarian and never eat meat\n</attachment>' },
  ] };
  assert.equal(memoryText(message), 'Return flight, two of us');
  assert.equal(memoryText({ role: 'user', content: [{ type: 'text', text: '<attachment>\nAttached places\n</attachment>' }] }), '');
});
