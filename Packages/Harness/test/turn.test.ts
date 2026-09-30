import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { ModelConfig } from '../src/configuration.ts';
import type { LedgerReader } from '../src/ports.ts';
import { assistLedgerForm, extractMemories, type HarnessHost, runTurn } from '../src/turn.ts';
import { MemoryStore } from './support/memoryStore.ts';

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
  pendingReceiptIds: async () => [], receipt: async () => null, referenceMessages: async () => [], proposalCards: async () => [],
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

test('runTurn seals context, validates and commits a proposal, then prepares the next turn', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', '晚饭 1200 日元我付的');
  const requests: any[] = [];
  const events: any[] = [];
  const turn = runTurn(host(store, [toolCall('propose_expense', { merchant: '晚饭', amount: '1200', currency: 'JPY', payer: '小明' }), say('已生成卡片。')], requests, events),
    { runId: 'R1', conversationId: 'C1', scope, model, apiKey: 'k', env, recover: false });
  assert.deepEqual(await turn.result, { status: 'complete' });
  assert.deepEqual(store.requests.map(r => r.boundary), ['input', 'tools:R1:2']);
  assert.deepEqual(store.transcript.map(e => e.message.role), ['user', 'assistant', 'toolResult', 'assistant']);
  assert.deepEqual([...store.executions.values()].map(e => e.isError), [false]);
  assert.match(JSON.stringify(requests[0].messages), /账本名称：京都/);
  assert.match(requests[0].messages[0].content, /你是记账 App「Musubicho」的助手/);
  assert.ok(events.some(e => e.type === 'tool_end'));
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

test('extractMemories completes jobs with verbatim evidence and fails invalid output', async () => {
  const store = new MemoryStore('C1');
  store.jobs.push({ runId: 'J1', text: '以后聚餐默认均摊', ledgerId: 'L1' }, { runId: 'J2', text: '记住我不吃香菜', ledgerId: null });
  await extractMemories(host(store, [
    say('{"memories":[{"key":"dining.split","text":"聚餐默认均摊","evidence":"聚餐默认均摊","operation":"remember"}]}'),
    say('{"memories":[{"key":"x","text":"t","evidence":"不存在","operation":"remember"}]}'),
  ]), { model, apiKey: 'k', env });
  assert.deepEqual(store.completed.map(c => c.runId), ['J1']);
  assert.deepEqual(store.failed.map(f => f.runId), ['J2']);
});

test('assistLedgerForm emits the normalized draft and keeps the conversation history', async () => {
  const store = new MemoryStore('F1');
  const events: any[] = [];
  const form = { name: '', note: '', members: [], currency: 'JPY', settlementCurrency: 'JPY' };
  const running = assistLedgerForm(host(store, [toolCall('fill_ledger_form', { name: ' 冲绳 ', currency: 'JPY', members: ['小林', '小林'] }), say('填好了。')], [], events),
    { conversationId: 'F1', knowsMe: true, form, text: '去冲绳', history: [], model, apiKey: 'k', env });
  const { result, history } = await running.result;
  assert.deepEqual(result, { status: 'complete' });
  const draft = events.find(e => e.type === 'ledger_draft').draft;
  assert.deepEqual([draft.name, draft.members], ['冲绳', ['小林']]);
  assert.equal(history.length, 4);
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
  assert.ok(JSON.stringify(requests[0].messages[1].content).includes('data:image/png;base64,iVBORw0KGgo='));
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
  store.jobs.push({ runId: 'J1', text: '以后聚餐默认均摊', ledgerId: 'L1' });
  await extractMemories(billed([sse([{ content: '{"memories":[]}' }], 'stop', tokens)]), { model, apiKey: 'k', env });
  const form = { name: '', note: '', members: [], currency: 'JPY', settlementCurrency: 'JPY' };
  await assistLedgerForm(billed([sse([{ content: '好' }], 'stop', tokens)]), { conversationId: 'F1', knowsMe: true, form, text: '去冲绳', history: [], model, apiKey: 'k', env }).result;
  assert.deepEqual(records.map(r => [r.kind, r.runId]), [['turn', 'R1'], ['memory', 'J1'], ['ledgerForm', null]]);
  assert.deepEqual(records[0].usage, { input: 200, cacheRead: 800, cacheWrite: 0, output: 50 });
});
