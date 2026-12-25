import assert from 'node:assert/strict';
import { test } from 'node:test';
import { getCurrentTools } from '@earendil-works/pi-ai/utils/transcript';

import type { ModelConfig } from '../src/configuration.ts';
import type { LedgerReader } from '../src/ports.ts';
import { createRelayStream, relaySnapshot } from '../src/agent/relay.ts';
import { assistLedgerForm, type HarnessHost, runTurn } from '../src/turn.ts';
import { MemoryStore } from './support/memoryStore.ts';
import { analysisContext } from './support/analysisFacts.ts';

const model: ModelConfig = {
  id: 'fixture', name: 'fixture', provider: 'openai', api: 'openai-completions', baseUrl: 'https://fixture.invalid/v1',
  reasoning: false, input: ['text'], contextWindow: 4096, maxTokens: 256, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};
const env = { now: 1_790_600_000_000, locale: 'en-US', timeZone: 'Asia/Tokyo', actorId: 'A1' };

const reader: LedgerReader = {
  ledgerFacts: async id => (id !== 'L1' ? null : {
    ledger: { id: 'L1', name: '京都', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null, startsOn: null, endsOn: null },
    exchangeRates: [], participants: [{ id: 'P1', name: '小明', deletedAt: null }], members: [{ participantId: 'P1', actorId: 'A1' }],
    places: [], expenses: [], transfers: [], plans: [],
  }),
  activeLedgers: async () => [], ledger: async () => null, profile: async () => null,
  conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
  chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
};

function sse(deltas: unknown[], finish = 'stop', usage?: unknown) {
  const chunks = [...deltas.map(delta => ({ delta, finish_reason: null })), { delta: {}, finish_reason: finish }];
  const text = chunks.map(choice => `data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, ...choice }] })}\n\n`).join('')
    + (usage ? `data: ${JSON.stringify({ id: 'r', choices: [], usage })}\n\n` : '') + 'data: [DONE]\n\n';
  return new Response(text, { headers: { 'content-type': 'text/event-stream' } });
}
const toolCall = (name: string, args: unknown) =>
  sse([{ tool_calls: [{ index: 0, id: 'call-1', type: 'function', function: { name, arguments: JSON.stringify(args) } }] }], 'tool_calls');
const say = (text: string) => sse([{ content: text }]);

function host(store: MemoryStore, replies: Response[], requests: any[] = [], events: any[] = []): HarnessHost {
  return {
    store, reader, emit: event => { events.push(event); },
    fetch: async (_url, init) => {
      requests.push(JSON.parse(String(init?.body)));
      const reply = replies.shift();
      if (!reply) throw new Error('unexpected model request');
      return reply;
    },
  };
}

const scope = { kind: 'ledger' as const, ledgerId: 'L1', defaultTargetId: null };

test('analysis tools execute through the shared turn and persist read results without cards', async () => {
  const store = new MemoryStore('2');
  store.begin('analysis', 'Check the expense, its split, and my remaining daily budget.');
  const context = analysisContext();
  const requests: any[] = [];
  const base = host(store, [
    toolCall('query_expenses', { view: 'summary' }),
    toolCall('get_expense', { expense_id: '100' }),
    toolCall('calculate', { expression: '(10000-6328.50)/3', decimal_places: 2 }),
    say('The remaining daily budget is 1223.83 CNY.'),
  ], requests);
  const result = await runTurn({ ...base, reader: context.reader }, {
    runId: 'analysis', conversationId: '2', scope: { ...scope, ledgerId: '1' }, model, apiKey: 'k', env: context.env, recover: false,
  }).result;
  assert.deepEqual(result, { status: 'complete' });
  const results = store.transcript.filter(e => e.message.role === 'toolResult').map(e => e.message);
  assert.deepEqual(results.map(r => [r.toolName, r.isError]), [['query_expenses', false], ['get_expense', false], ['calculate', false]]);
  assert.equal(JSON.parse(results[0].content[0].text).matched_count, 3);
  assert.equal(JSON.parse(results[1].content[0].text).expense.payments[0].money.amount, '30.00');
  assert.equal(JSON.parse(results[2].content[0].text).value, '1223.83');
  assert.ok(!JSON.stringify(results).includes('pending_confirmation'));
  assert.equal(requests.length, 4);
});

test('a pending arithmetic call is recovered and a calculation error is recoverable', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', 'Verify a calculation.', 'U1');
  await store.checkpoint('C1', 'R1', 'R1:1', JSON.stringify({ role: 'assistant', stopReason: 'toolUse', api: 'openai-completions', provider: 'openai', model: 'fixture', timestamp: 1,
    content: [{ type: 'toolCall', id: 'calculate-1', name: 'calculate', arguments: { expression: '1/0' } }] }));
  store.runs.get('R1')!.status = 'failed';
  store.runs.set('R2', { id: 'R2', userMessageId: 'U1', status: 'running', createdAt: 1 });
  const result = await runTurn(host(store, [toolCall('calculate', { expression: '1/3', decimal_places: 2 }), say('0.33')]),
    { runId: 'R2', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: true }).result;
  assert.deepEqual(result, { status: 'complete' });
  const results = store.transcript.filter(e => e.message.role === 'toolResult').map(e => e.message);
  assert.equal(JSON.parse(results[0].content[0].text).code, 'division_by_zero');
  assert.equal(results[0].isError, true);
  assert.equal(JSON.parse(results[1].content[0].text).value, '0.33');
  assert.equal(results[1].isError, false);
});

test('runTurn seals context, validates and commits a proposal, then prepares the next turn', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', '晚饭 1200 日元我付的');
  const requests: any[] = [];
  const events: any[] = [];
  const turn = runTurn(host(store, [toolCall('propose_expense', { merchant: '晚饭', amount: '1200', currency: 'JPY', payer: '小明' }), say('已生成卡片。')], requests, events),
    { runId: 'R1', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false });
  assert.deepEqual(await turn.result, { status: 'complete' });
  assert.deepEqual(store.requests.map(r => r.boundary), ['input', 'tools:R1:2']);
  assert.deepEqual(store.requests.map(r => r.compacted), [false, false]);
  assert.deepEqual(store.transcript.map(e => e.message.role), ['user', 'assistant', 'toolResult', 'assistant']);
  assert.deepEqual([...store.executions.values()].map(e => e.isError), [false]);
  assert.match(JSON.stringify(requests[0].messages), /<ledger name=\\"京都\\"/);
  assert.match(requests[0].messages[0].content, /You are Nyatabi's assistant/);
  assert.ok(events.some(e => e.type === 'tool_end'));
});

test('runTurn attaches the place the user picked on an earlier card when the proposal refers to it', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', '就在这家吃了 1200');
  const earlier = [{ ref: 1002, name: 'Ichiran', address: '道頓堀 1', latitude: 34.668, longitude: 135.501, placeId: 'apple-1', provider: 'apple' as const }];
  const turn = runTurn(host(store, [toolCall('propose_expense', { merchant: 'Ichiran', amount: '1200', currency: 'JPY', payer: '小明', place: { name: 'Ichiran', ref: 1002 } }), say('好了。')]),
    { runId: 'R1', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false, placeRefs: { base: 2000, earlier } });
  assert.deepEqual(await turn.result, { status: 'complete' });
  const commit = store.ops.find(op => op.op === 'commitToolExecution') as { commit: { outcome: { places?: unknown } } };
  assert.deepEqual(commit.commit.outcome.places, { place: { provider: 'apple', placeId: 'apple-1', name: 'Ichiran', address: '道頓堀 1', latitude: 34.668, longitude: 135.501 } });
});

test('runTurn returns a rejected proposal to the model as a tool error', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', '记一笔');
  const turn = runTurn(host(store, [toolCall('propose_expense', { merchant: 'x', amount: '5', currency: 'JPY', payer: 'Bob' }), say('找不到 Bob。')]),
    { runId: 'R1', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false });
  assert.deepEqual(await turn.result, { status: 'complete' });
  const result = store.transcript.find(e => e.message.role === 'toolResult')!.message;
  assert.equal(result.isError, true);
  assert.equal(result.content[0].text, '找不到成员「Bob」');
});

test('runTurn recovers pending tool calls under the resumed run before calling the model', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', '记一笔', 'U1');
  await store.checkpoint('C1', 'R1', 'R1:1', JSON.stringify({ role: 'assistant', stopReason: 'toolUse', api: 'openai-completions', provider: 'openai', model: 'fixture', timestamp: 1,
    content: [{ type: 'toolCall', id: 'call-9', name: 'propose_expense', arguments: { merchant: 'x', amount: '5', currency: 'JPY', payer: '小明' } }] }));
  store.runs.get('R1')!.status = 'failed';
  store.runs.set('R2', { id: 'R2', userMessageId: 'U1', status: 'running', createdAt: 1 });
  const requests: any[] = [];
  const turn = runTurn(host(store, [say('补上了。')], requests), { runId: 'R2', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: true });
  assert.deepEqual(await turn.result, { status: 'complete' });
  assert.ok(store.transcript.some(e => e.id === 'recovered:R1:1:call-9'));
  assert.match(JSON.stringify(requests[0].messages), /pending_confirmation/);
});

test('assistLedgerForm emits the normalized draft and keeps the conversation history', async () => {
  const store = new MemoryStore('F1');
  const events: any[] = [];
  const requests: any[] = [];
  const form = { name: '', note: '', members: [], currency: 'JPY', settlementCurrency: 'JPY' };
  const running = assistLedgerForm(host(store, [toolCall('fill_ledger_form', { name: ' 冲绳 ', currency: 'JPY', members: ['小林', '小林'] }), say('填好了。')], requests, events),
    { conversationId: 'F1', knowsMe: true, form, text: '去冲绳', history: [], model, apiKey: 'k', env });
  const { result, history } = await running.result;
  assert.deepEqual(result, { status: 'complete' });
  const draft = events.find(e => e.type === 'ledger_draft').draft;
  assert.deepEqual([draft.name, draft.members], ['冲绳', ['小林']]);
  assert.equal(history.length, 5);
  assert.doesNotMatch(requests[0].messages[0].content, /user_context/);
  assert.match(requests[0].messages[1].content[0].text, /^<user_context>\n<response_language>en-US<\/response_language>/);
  assert.ok(requests[0].messages[2].content[0].text.startsWith('<sent_at>2026-09-28 Mon 21:53 +09:00</sent_at>\n<form note='));
  assert.equal(history.filter((entry: any) => entry.message.content?.[0]?.text?.startsWith('<user_context')).length, 1);
});

test('the form assistant streams through the host relay with its own usage kind', async () => {
  const store = new MemoryStore('F4');
  const events: any[] = [];
  const sent: any[] = [];
  const usage = { input: 1, output: 1, cacheRead: 0, cacheWrite: 0, totalTokens: 2, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } };
  const base = { role: 'assistant', api: 'openai-completions', provider: 'openai', model: 'fixture', usage, timestamp: 1 } as const;
  const replies = [
    { ...base, stopReason: 'toolUse', content: [{ type: 'toolCall', id: 'call-1', name: 'fill_ledger_form', arguments: { name: '冲绳', currency: 'JPY', members: [] } }] },
    { ...base, stopReason: 'stop', content: [{ type: 'text', text: '填好了。' }] },
  ];
  const transport = { url: 'https://relay.invalid/api/agent/model', token: 't', runId: 'r', conversationId: 'F4', turnId: 'u', timeZone: 'UTC' };
  const relayFetch = (async (_url: unknown, init?: RequestInit) => {
    sent.push(JSON.parse(String(init?.body)));
    return new Response(relaySnapshot(replies[sent.length - 1] as never, true).map(event => `data: ${JSON.stringify(event)}\n`).join(''));
  }) as typeof fetch;
  const relayed: HarnessHost = { ...host(store, [], [], events), fetch: async () => { throw new Error('the form must not call the model directly'); },
    stream: kind => createRelayStream(transport, relayFetch, kind) };
  const running = assistLedgerForm(relayed, { conversationId: 'F4', knowsMe: true, form: { name: '', note: '', members: [], currency: 'JPY', settlementCurrency: 'JPY' },
    text: '去冲绳', history: [], model, apiKey: 'cloud', env });
  assert.deepEqual((await running.result).result, { status: 'complete' });
  assert.equal(events.find(e => e.type === 'ledger_draft').draft.name, '冲绳');
  assert.deepEqual(sent.map(body => body.kind), ['ledgerForm', 'ledgerForm']);
  assert.deepEqual(getCurrentTools(sent[0].context.messages).map(tool => tool.name), ['fill_ledger_form']);
});

test('the plan form fills one plan from text and a screenshot, then reports planForm usage', async () => {
  const store = new MemoryStore('F2');
  const events: any[] = [];
  const requests: any[] = [];
  const records: any[] = [];
  const form = { kind: 'sight', title: '', startDate: '2026-12-16' };
  const args = { kind: 'flight', title: ' NH919 ', startDate: '2026-12-15', startTime: '09:20', endDate: '2026-12-15', endTime: '13:10',
    timeZone: 'Asia/Shanghai', endTimeZone: 'Asia/Tokyo', confirmation: '12A', place: { name: '浦东机场 T2' }, endPlace: { name: '羽田机场 T3' } };
  const running = assistLedgerForm({ ...host(store, [toolCall('fill_plan_form', args), say('填好了。')], requests, events), usage: r => { records.push(r); } }, {
    kind: 'plan', conversationId: 'F2', knowsMe: true, form, text: '这张机票', history: [], model: { ...model, input: ['text', 'image'] }, apiKey: 'k', env,
    trip: { startsOn: '2026-12-15', endsOn: '2026-12-22', timeZone: 'Asia/Tokyo' }, images: [{ mimeType: 'image/png', data: 'iVBORw0KGgo=' }],
  });
  assert.deepEqual((await running.result).result, { status: 'complete' });
  const draft = events.find(e => e.type === 'plan_draft').draft;
  assert.equal(draft.title, 'NH919');
  assert.deepEqual([draft.kind, draft.startTime, draft.endTimeZone, draft.endPlace.name], ['flight', '09:20', 'Asia/Tokyo', '羽田机场 T3']);
  assert.deepEqual(requests[0].tools.map((t: any) => t.function.name), ['fill_plan_form']);
  assert.match(requests[0].messages[0].content, /2026-12-15/);
  assert.ok(JSON.stringify(requests[0].messages[2].content).includes('data:image/png;base64,iVBORw0KGgo='));
  assert.deepEqual(records.map(r => r.kind), ['planForm', 'planForm']);
});

test('the plan form rejects a draft with an unknown kind instead of emitting it', async () => {
  const store = new MemoryStore('F3');
  const events: any[] = [];
  const running = assistLedgerForm(host(store, [toolCall('fill_plan_form', { kind: 'boat', title: 'x' }), say('好')], [], events), {
    kind: 'plan', conversationId: 'F3', knowsMe: true, form: { kind: 'sight', title: '' }, text: 'x', history: [], model, apiKey: 'k', env,
  });
  await running.result;
  assert.equal(events.some(e => e.type === 'plan_draft'), false);
});

test('the usage callback reports every model response with its kind and run', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', '你好');
  const records: any[] = [];
  const billed = (replies: Response[]) => ({ ...host(store, replies), usage: (record: any) => { records.push(record); } });
  const tokens = { prompt_tokens: 1000, prompt_cache_hit_tokens: 800, completion_tokens: 50 };
  await runTurn(billed([sse([{ content: '好' }], 'stop', tokens)]), { runId: 'R1', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false }).result;
  store.runs.get('R1')!.status = 'complete';
  store.begin('R2', '再说一句');
  await runTurn(billed([sse([{ content: '好' }], 'stop', tokens)]), { runId: 'R2', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false }).result;
  const form = { name: '', note: '', members: [], currency: 'JPY', settlementCurrency: 'JPY' };
  await assistLedgerForm(billed([sse([{ content: '好' }], 'stop', tokens)]), { conversationId: 'F1', knowsMe: true, form, text: '去冲绳', history: [], model, apiKey: 'k', env }).result;
  assert.deepEqual(records.map(r => [r.kind, r.runId, r.cold]), [['turn', 'R1', true], ['turn', 'R2', false], ['ledgerForm', null, false]]);
  assert.deepEqual(records[0].usage, { input: 200, cacheRead: 800, cacheWrite: 0, output: 50 });
  assert.match(JSON.parse(records[1].prompt).messages.at(-1).content, /<sent_at>.*<\/sent_at>\n再说一句$/);
});

test('the prompt and tools follow the ledger: trips get trip rules and plans, other ledgers only expenses, home no expense rules, and only ledgers made from a home chat can read it back', async () => {
  const system = async (trip: boolean, scopeKind: 'ledger' | 'home', reference = false) => {
    const store = new MemoryStore('C1');
    store.begin('R1', '你好');
    const requests: any[] = [];
    const tripReader: LedgerReader = {
      ...reader,
      ledger: async () => ({ id: 'L1', name: '京都', startsOn: trip ? '2027-01-08' : null, endsOn: trip ? '2027-01-12' : null, timeZone: 'Asia/Tokyo' }),
      conversation: async id => ({ id, scope: scopeKind, ledgerId: scopeKind === 'ledger' ? 'L1' : null,
        referenceConversationId: reference ? 'H1' : null, referenceUntil: reference ? '2026-10-01 00:00:00.000' : null }),
    };
    const turn = runTurn({ ...host(store, [say('好')], requests), reader: tripReader },
      { runId: 'R1', conversationId: 'C1', scope: scopeKind === 'ledger' ? scope : { kind: 'home', ledgerId: null, defaultTargetId: null },
        model, apiKey: 'k', env, recover: false });
    assert.deepEqual(await turn.result, { status: 'complete' });
    return { prompt: requests[0].messages[0].content as string, tools: requests[0].tools.map((t: any) => t.function.name) };
  };
  const trip = await system(true, 'ledger');
  assert.match(trip.prompt, /This ledger is a trip/);
  assert.match(trip.prompt, /<tool name="propose_plans">/);
  assert.deepEqual(trip.tools, ['get_current_location', 'search_nearby_places', 'recall_footprint', 'ask_place', 'ask_date', 'ask_people', 'propose_expense', 'propose_expense_changes', 'propose_backfill', 'propose_repayment', 'search_chat_history', 'read_chat_history', 'propose_plans', 'propose_plan_changes', 'propose_booking', 'query_expenses', 'get_expense', 'calculate']);
  assert.doesNotMatch(trip.prompt, /read_reference_conversation/);
  const fromHome = await system(true, 'ledger', true);
  assert.deepEqual(fromHome.tools, ['get_current_location', 'search_nearby_places', 'recall_footprint', 'ask_place', 'ask_date', 'ask_people', 'propose_expense', 'propose_expense_changes', 'propose_backfill', 'propose_repayment', 'search_chat_history', 'read_chat_history', 'propose_plans', 'propose_plan_changes', 'propose_booking', 'query_expenses', 'get_expense', 'calculate']);
  assert.match(fromHome.prompt, /<tool name="read_chat_history">/);
  const flat = await system(false, 'ledger');
  assert.doesNotMatch(flat.prompt, /This ledger is a trip|propose_plans/);
  assert.match(flat.prompt, /<tool name="propose_expense">\n<instructions>\n/);
  assert.deepEqual(flat.tools, ['get_current_location', 'search_nearby_places', 'recall_footprint', 'ask_place', 'ask_date', 'ask_people', 'propose_expense', 'propose_expense_changes', 'propose_backfill', 'propose_repayment', 'search_chat_history', 'read_chat_history', 'query_expenses', 'get_expense', 'calculate']);
  const home = await system(false, 'home');
  assert.doesNotMatch(home.prompt, /<tool name="propose_expense">/);
  assert.deepEqual(home.tools, ['get_current_location', 'search_nearby_places', 'ask_place', 'ask_date', 'propose_ledger', 'calculate', 'search_chat_history', 'read_chat_history']);
});

test('the model can read further back in the home chat the ledger came from', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', '我们当时说住哪来着');
  const requests: any[] = [];
  const history = [{ id: 'm2', role: 'assistant', text: '好的，那霸两晚。' }, { id: 'm1', role: 'user', text: '前两晚住那霸' }];
  const referenced: LedgerReader = {
    ...reader,
    conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: 'H1', referenceUntil: '2026-10-01 00:00:00.000' }),
    chatHistory: async (_run, op, args) => { assert.equal(op, 'read'); assert.equal(args.scope, 'origin'); return { messages: [history[1]] }; }, referenceMessages: async (_c, _u, before, limit) => history.slice(before ? history.findIndex(m => m.id === before) + 1 : 0).slice(0, limit),
  };
  const turn = runTurn({ ...host(store, [toolCall('read_chat_history', { scope: 'origin', anchor_message_id: 'm1' }), say('前两晚住那霸。')], requests), reader: referenced },
    { runId: 'R1', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false });
  assert.deepEqual(await turn.result, { status: 'complete' });
  const result = store.transcript.find(e => e.message.role === 'toolResult')!.message;
  assert.equal(result.isError, false);
  assert.deepEqual(JSON.parse(result.content[0].text).messages, [history[1]]);
  assert.match(JSON.stringify(requests[0].messages), /<reference_conversation id=\\"H1\\"/);
});

function pastTurns(store: MemoryStore, count: number, text: (i: number) => string, usage?: Record<string, unknown>) {
  for (let i = 0; i < count; i++) {
    const sequence = store.transcript.length + 1;
    store.transcript.push({ id: `P${i}-user`, sequence, runId: `P${i}`, source: null, message: { role: 'user', content: text(i), timestamp: 1_790_500_000_000 } });
    store.transcript.push({ id: `P${i}:1`, sequence: sequence + 1, runId: `P${i}`, source: null,
      message: { role: 'assistant', content: [{ type: 'text', text: '好' }], stopReason: 'stop', timestamp: 1_790_500_000_000, ...(usage ? { usage } : {}) } });
    store.runs.set(`P${i}`, { id: `P${i}`, userMessageId: `P${i}-user`, status: 'complete', createdAt: 1_790_500_000_000 });
  }
}

test('a conversation whose last request neared the 200K token cap is compacted even when its stored text is small', async () => {
  const run = async (tokens: number) => {
    const store = new MemoryStore('C1');
    pastTurns(store, 5, i => `第 ${i} 轮`, { input: 1, cacheRead: 0, cacheWrite: 0, output: 1, request: { input: 2000, cacheRead: tokens - 2000, cacheWrite: 0 } });
    store.begin('R1', '继续');
    const requests: any[] = [];
    const replies = [say('<summary>之前聊了五轮。</summary>'), say('好。')];
    await runTurn(host(store, replies, requests), { runId: 'R1', conversationId: 'C1', scope, model: { ...model, contextWindow: 1_000_000 }, apiKey: 'k', env, recover: false }).result;
    return store.sessions.at(-1)?.summary ?? '';
  };
  assert.equal(await run(165_000), '之前聊了五轮。');
  assert.equal(await run(150_000), '');
});

test('compaction tells the host when it starts and ends, and marks the request it seals', async () => {
  const store = new MemoryStore('C1');
  pastTurns(store, 5, i => `第 ${i} 轮`, { input: 1, cacheRead: 0, cacheWrite: 0, output: 1, request: { input: 2000, cacheRead: 163_000, cacheWrite: 0 } });
  store.begin('R1', '继续');
  const events: any[] = [];
  const result = await runTurn(host(store, [say('<summary>之前聊了五轮。</summary>'), say('好。')], [], events),
    { runId: 'R1', conversationId: 'C1', scope, model: { ...model, contextWindow: 1_000_000 }, apiKey: 'k', env, recover: false }).result;
  assert.deepEqual(result, { status: 'complete' });
  const types = events.map(e => e.type);
  assert.deepEqual(types.slice(0, 2), ['compaction_start', 'compaction_end']);
  assert.ok(types.indexOf('segment') > 1);
  assert.deepEqual(store.requests.map(r => r.compacted), [true]);
});

test('a compaction that writes no summary fails the turn with the compactionInvalid code', async () => {
  const store = new MemoryStore('C1');
  pastTurns(store, 5, i => `第 ${i} 轮`, { input: 1, cacheRead: 0, cacheWrite: 0, output: 1, request: { input: 2000, cacheRead: 163_000, cacheWrite: 0 } });
  store.begin('R1', '继续');
  const events: any[] = [];
  const result = await runTurn(host(store, [say('')], [], events),
    { runId: 'R1', conversationId: 'C1', scope, model: { ...model, contextWindow: 1_000_000 }, apiKey: 'k', env, recover: false }).result;
  assert.deepEqual(result, { status: 'failed', error: 'compactionInvalid' });
  assert.deepEqual(events.map(e => e.type), ['compaction_start']);
  assert.equal(store.requests.length, 0);
});

test('compaction appends an instruction to the session as it stands, so the prefix stays cached, and the summary opens the next session', async () => {
  const store = new MemoryStore('C1');
  pastTurns(store, 5, i => `第 ${i} 轮`);
  store.begin('R0', '先聊一句', undefined, Date.parse('2026-09-28T12:00:00+09:00'));
  const requests: any[] = [];
  await runTurn(host(store, [say('好')], requests), { runId: 'R0', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false }).result;
  store.runs.get('R0')!.status = 'complete';
  const last = store.transcript.findLast(e => e.message.role === 'assistant')!;
  last.message.usage = { input: 1, cacheRead: 0, cacheWrite: 0, output: 1, request: { input: 1000, cacheRead: 170_000, cacheWrite: 0 } };

  store.begin('R1', '继续');
  await runTurn(host(store, [say('<summary>五轮闲聊，没有待办。</summary>'), say('好。')], requests), { runId: 'R1', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false }).result;
  const [before, compaction, after] = requests;
  assert.deepEqual(compaction.messages.slice(0, before.messages.length), before.messages);
  assert.deepEqual(compaction.tools, before.tools);
  assert.equal(compaction.messages[0].content, before.messages[0].content);
  const instruction = compaction.messages.at(-1).content;
  const text = typeof instruction === 'string' ? instruction : instruction[0].text;
  assert.match(text, /^<compaction_request>\nThis conversation is being compacted\. Write a summary that replaces every message before the user message stamped <sent_at>2026-09-2\d \w{3} \d\d:\d\d \+09:00<\/sent_at>/);
  assert.match(text, /Never say whether a card is pending, confirmed or dismissed/);
  assert.match(JSON.stringify(after.messages), /<history_summary through=\\"\d+\\"[^>]*>\\n五轮闲聊，没有待办。\\n<\/history_summary>/);
});

test('recovery reuses a committed query even when its original ledger is no longer accessible', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', 'Read the totals.', 'U1');
  const argumentsJSON = JSON.stringify({ view: 'summary' });
  await store.checkpoint('C1', 'R1', 'R1:1', JSON.stringify({ role: 'assistant', stopReason: 'toolUse', timestamp: 1,
    content: [{ type: 'toolCall', id: 'query-1', name: 'query_expenses', arguments: JSON.parse(argumentsJSON) }] }));
  const saved = await store.commitToolExecution({ conversationId: 'C1', runId: 'R1', assistantMessageId: 'R1:1', toolCallId: 'query-1',
    name: 'query_expenses', arguments: argumentsJSON, outcome: { text: '{"snapshot_id":"original","matched_count":31}' } });
  store.runs.get('R1')!.status = 'failed';
  store.runs.set('R2', { id: 'R2', userMessageId: 'U1', status: 'running', createdAt: 1 });
  let conversationReads = 0;
  const unavailable = { ...reader, conversation: async () => { conversationReads++; throw new Error('ledger unavailable'); } };
  const result = await runTurn({ ...host(store, [say('31 expenses.')]), reader: unavailable },
    { runId: 'R2', conversationId: 'C1', scope: { kind: 'home', ledgerId: null, defaultTargetId: null }, model, apiKey: 'k', env, recover: true }).result;
  assert.deepEqual(result, { status: 'complete' });
  assert.equal(conversationReads, 0);
  const recovered = store.transcript.find(e => e.id === 'recovered:R1:1:query-1')!;
  assert.deepEqual(recovered.message, JSON.parse(saved.resultJSON));
});

test('completed ledger retains analysis, rejects stale proposals, and regains tools when reopened', async () => {
  const context = analysisContext();
  const facts = (await context.reader.ledgerFacts('1'))!;
  facts.ledger.archivedAt = '2026-10-05 00:00:00.000';
  const store = new MemoryStore('2');
  store.begin('completed', 'Query my completed ledger.');
  const requests: any[] = [];
  const base = host(store, [toolCall('query_expenses', { view: 'summary' }), say('Analysis complete.')], requests);
  const request = { runId: 'completed', conversationId: '2', scope: { ...scope, ledgerId: '1' }, model, apiKey: 'k', env: context.env, recover: false };
  assert.deepEqual(await runTurn({ ...base, reader: context.reader }, request).result, { status: 'complete' });
  assert.ok(requests[0].tools.every((t: any) => !t.function.name.startsWith('propose_')));
  assert.ok(store.transcript.some(e => e.message.role === 'toolResult' && !e.message.isError));
  const { validateTool } = await import('./support/validateTool.ts');
  for (const name of ['propose_expense', 'propose_repayment', 'propose_plans', 'propose_plan_changes', 'propose_booking']) {
    const result = await validateTool(name, {}, { ...context, conversationId: '2' });
    assert.ok('error' in result && result.error.includes('read-only'));
  }
  facts.ledger.archivedAt = null;
  store.runs.get('completed')!.status = 'complete';
  store.begin('reopened', 'What can I do now?');
  const resumed = host(store, [say('You can add expenses.')], requests);
  assert.deepEqual(await runTurn({ ...resumed, reader: context.reader }, { ...request, runId: 'reopened' }).result, { status: 'complete' });
  assert.ok(requests.at(-1).tools.some((t: any) => t.function.name === 'propose_expense'));
});

test('a server turn pauses at the first client call and the device resumes only unfinished calls', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', 'Find earlier messages and check the sum.');
  const calls = [
    { id: 'sum-before', name: 'calculate', arguments: { expression: '2+3' } },
    { id: 'history', name: 'search_chat_history', arguments: { queries: ['Kyoto'] } },
    { id: 'sum-after', name: 'calculate', arguments: { expression: '5+6' } },
  ];
  const request = { runId: 'R1', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false };
  const replies = [sse([{ tool_calls: calls.map((call, index) => ({ index, id: call.id, type: 'function', function: { name: call.name, arguments: JSON.stringify(call.arguments) } })) }], 'tool_calls')];
  const remote = host(store, replies);
  const paused = await runTurn({ ...remote, executionLocation: 'server', cloudEnabled: true }, request).result;
  assert.equal(paused.status, 'requires_execution_location');
  assert.deepEqual(store.transcript.filter(e => e.message.role === 'toolResult').map(e => e.message.toolCallId), ['sum-before']);
  assert.equal(store.executions.size, 1);
  let reads = 0;
  const local = { ...host(store, [say('Found it.')]), cloudEnabled: true, executionLocation: 'client' as const,
    reader: { ...reader, chatHistory: async () => { reads++; return { matches: [], has_more: false, coverage: { complete: true } }; } } };
  assert.deepEqual(await runTurn(local, { ...request, recover: true }).result, { status: 'complete' });
  assert.equal(reads, 1);
  assert.deepEqual(store.transcript.filter(e => e.message.role === 'toolResult').map(e => e.message.toolCallId), calls.map(c => c.id));
  assert.equal(store.executions.size, 3);
});

test('SDK argument coercion cannot silently replace a null history limit with a default', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', 'Find a hotel');
  const result = await runTurn({ ...host(store, [toolCall('search_chat_history', { queries: ['hotel'], limit: null }), say('Please give a valid limit.')]), executionLocation: 'server', cloudEnabled: true },
    { runId: 'R1', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false }).result;
  assert.equal(result.status, 'complete');
  const tool = store.transcript.find(e => e.message.role === 'toolResult')!.message;
  assert.equal(tool.isError, true);
  assert.match(tool.content[0].text, /limit/);
});

test('a server-only capability is hidden locally and exposed with a durable boundary in cloud mode', async () => {
  const { calculateTool } = await import('../src/tools/calculate.ts');
  const calculateDefinition = calculateTool.definition;
  const original = calculateDefinition.execution;
  calculateDefinition.execution = 'server';
  try {
    for (const cloudEnabled of [false, true]) {
      const store = new MemoryStore('C1');
      store.begin('R1', 'Calculate');
      const requests: any[] = [];
      const result = await runTurn({ ...host(store, [toolCall('calculate', { expression: '2+3' }), say('Unavailable.')], requests), cloudEnabled, executionLocation: 'client' },
        { runId: 'R1', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false }).result;
      assert.equal(requests[0].tools.some((t: any) => t.function.name === 'calculate'), cloudEnabled);
      assert.equal(result.status, cloudEnabled ? 'requires_execution_location' : 'complete');
      if (cloudEnabled) assert.equal(store.executions.size, 0);
      else assert.equal(store.transcript.find(e => e.message.role === 'toolResult')!.message.isError, true);
    }
  } finally { calculateDefinition.execution = original; }
});
