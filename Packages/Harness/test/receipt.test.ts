import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { ModelConfig } from '../src/configuration.ts';
import type { LedgerReader } from '../src/ports.ts';
import { formToolDefinitions } from '../src/scenes/index.ts';
import { assistLedgerForm, type HarnessHost } from '../src/turn.ts';
import { MemoryStore } from './support/memoryStore.ts';

const model: ModelConfig = {
  id: 'fixture', name: 'fixture', provider: 'openai', api: 'openai-completions', baseUrl: 'https://fixture.invalid/v1',
  reasoning: false, input: ['text', 'image'], contextWindow: 4096, maxTokens: 256, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};
const env = { now: Date.parse('2026-10-02T12:00:00+09:00'), locale: 'en-US', timeZone: 'Asia/Tokyo', actorId: 'A1' };
const ledger = { id: 'L1', name: 'Kyoto', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: null as string | null, endsOn: null as string | null, timeZone: 'Asia/Tokyo' };

function reader(trip = false): LedgerReader {
  const current = trip ? { ...ledger, startsOn: '2026-10-01', endsOn: '2026-10-05' } : ledger;
  return {
    ledgerFacts: async id => (id !== 'L1' ? null : {
      ledger: current, exchangeRates: [],
      participants: [{ id: 'P1', name: 'Mia', deletedAt: null, isGuest: 0 }, { id: 'P2', name: 'Zhou', deletedAt: null, isGuest: 0 }],
      members: [{ participantId: 'P1', actorId: 'A1' }], places: [], expenses: [], transfers: [],
      plans: trip ? [{ id: 'N1', kind: 'food', title: 'Ichiran', startDate: '2026-10-02', startTime: '12:00', deletedAt: null, canceledAt: null }] : [],
    }),
    activeLedgers: async () => [], ledger: async () => current, profile: async () => null,
    conversation: async () => { throw new Error('a receipt run must not read a conversation'); },
    chatHistory: async () => { throw new Error('a receipt run must not read chat history'); },
    referenceMessages: async () => [], proposalCards: async () => [],
  };
}

function sse(deltas: unknown[], finish = 'stop') {
  const chunks = [...deltas.map(delta => ({ delta, finish_reason: null })), { delta: {}, finish_reason: finish }];
  const text = chunks.map(choice => `data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, ...choice }] })}\n\n`).join('') + 'data: [DONE]\n\n';
  return new Response(text, { headers: { 'content-type': 'text/event-stream' } });
}
const toolCall = (name: string, args: unknown) =>
  sse([{ tool_calls: [{ index: 0, id: 'call-1', type: 'function', function: { name, arguments: JSON.stringify(args) } }] }], 'tool_calls');
const say = (text: string) => sse([{ content: text }]);

function host(replies: Response[], requests: any[], events: any[], records: any[] = [], trip = false): HarnessHost {
  return {
    store: new MemoryStore('unused'), reader: reader(trip), emit: event => { events.push(event); }, usage: record => { records.push(record); },
    fetch: async (_url, init) => {
      requests.push(JSON.parse(String(init?.body)));
      const reply = replies.shift();
      if (!reply) throw new Error('unexpected model request');
      return reply;
    },
  };
}

const image = { mimeType: 'image/jpeg', data: '/9j/4AAQSkZJRg==' };
const bill = { merchant: 'Ichiran', amount: '3480', currency: 'JPY', payer: 'Mia',
  items: [{ name: 'Ramen', amount: '1960', quantity: 2 }, { name: 'Kaedama', amount: '420' }, { name: 'Egg', amount: '280' }, { name: 'Beer', amount: '820' }] };
const base = { conversationId: 'RX1', knowsMe: true, history: [], model, apiKey: 'k', env, ledgerId: 'L1' };
const userText = (request: any) => JSON.stringify(request.messages.filter((m: any) => m.role === 'user').at(-1).content);

test('a receipt run offers only propose_expense and emits the proposal as a receipt draft', async () => {
  const requests: any[] = [], events: any[] = [], records: any[] = [];
  const running = assistLedgerForm(host([toolCall('propose_expense', bill), say('Done.')], requests, events, records),
    { ...base, kind: 'receipt', form: null, text: 'the beer was mine', images: [image] });
  assert.deepEqual((await running.result).result, { status: 'complete' });
  assert.deepEqual(events.find(e => e.type === 'receipt_draft').draft, bill);
  assert.deepEqual(requests[0].tools.map((t: any) => t.function.name), ['propose_expense']);
  assert.equal('receipt_id' in requests[0].tools[0].function.parameters.properties, false);
  assert.equal('plan' in requests[0].tools[0].function.parameters.properties, false);
  const sent = userText(requests[0]);
  assert.match(sent, /<members>Mia, Zhou<\/members>/);
  assert.match(sent, /<current_user>Mia<\/current_user>/);
  assert.match(sent, /the beer was mine/);
  assert.ok(sent.includes('data:image/jpeg;base64,/9j/4AAQSkZJRg=='));
  assert.doesNotMatch(sent, /<balances|<expenses|<receipts|<form/);
  assert.deepEqual(records.map(r => r.kind), ['receipt', 'receipt']);
});

test('a receipt in a trip ledger can link the expense to a plan', async () => {
  const requests: any[] = [], events: any[] = [];
  const running = assistLedgerForm(host([toolCall('propose_expense', { ...bill, plan: 'Ichiran' }), say('Done.')], requests, events, [], true),
    { ...base, kind: 'receipt', form: null, text: '', images: [image] });
  await running.result;
  assert.equal(events.find(e => e.type === 'receipt_draft').draft.plan, 'Ichiran');
  assert.equal('plan' in requests[0].tools[0].function.parameters.properties, true);
  assert.match(userText(requests[0]), /<plans/);
});

test('the expense form run offers only fill_expense_form and sends the current form', async () => {
  const requests: any[] = [], events: any[] = [], records: any[] = [];
  const form = { merchant: '', amount: '', currency: 'JPY', payer: 'Zhou', consumers: ['Zhou'] };
  const filled = { ...bill, payer: 'Zhou', consumers: ['Zhou'] };
  const running = assistLedgerForm(host([toolCall('fill_expense_form', filled), say('Filled in.')], requests, events, records),
    { ...base, kind: 'expense', form, text: '', images: [image] });
  assert.deepEqual((await running.result).result, { status: 'complete' });
  assert.deepEqual(events.find(e => e.type === 'expense_draft').draft, filled);
  assert.equal(events.some(e => e.type === 'receipt_draft'), false);
  assert.deepEqual(requests[0].tools.map((t: any) => t.function.name), ['fill_expense_form']);
  const sent = userText(requests[0]);
  assert.match(sent, /<form /);
  assert.match(sent, /\\"payer\\":\\"Zhou\\"/);
  assert.deepEqual(records.map(r => r.kind), ['expenseForm', 'expenseForm']);
});

test('a draft whose items do not add up is returned to the model instead of being emitted', async () => {
  const requests: any[] = [], events: any[] = [];
  const running = assistLedgerForm(host([toolCall('propose_expense', { ...bill, amount: '9999' }), say('I could not read the total.')], requests, events),
    { ...base, kind: 'receipt', form: null, text: '', images: [image] });
  await running.result;
  assert.equal(events.some(e => e.type === 'receipt_draft'), false);
  assert.match(JSON.stringify(requests[1].messages.at(-1)), /项目金额合计与账单总额不符/);
});

test('an unknown member or a missing ledger never produces a draft', async () => {
  const events: any[] = [];
  await assistLedgerForm(host([toolCall('propose_expense', { ...bill, payer: 'Nobody' }), say('Who paid?')], [], events),
    { ...base, kind: 'receipt', form: null, text: '', images: [image] }).result;
  assert.equal(events.some(e => e.type === 'receipt_draft'), false);
  await assert.rejects(assistLedgerForm(host([], [], events), { ...base, ledgerId: 'L9', kind: 'receipt', form: null, text: '', images: [image] }).result);
});

test('each receipt kind publishes exactly its own tool for the relay to pin', () => {
  assert.deepEqual(formToolDefinitions('receipt').map(t => t.name), ['propose_expense']);
  assert.deepEqual(formToolDefinitions('expense', true).map(t => t.name), ['fill_expense_form']);
  assert.equal('plan' in (formToolDefinitions('expense', true)[0].parameters.properties as object), true);
  assert.equal('receipt_id' in (formToolDefinitions('expense')[0].parameters.properties as object), false);
});

const systemText = (request: any) => JSON.stringify(request.messages.filter((m: any) => m.role === 'system' || m.role === 'developer'));

test('a spoken expense with no images gets the spoken prompt and the raw sentence', async () => {
  const requests: any[] = [], events: any[] = [];
  const spoken = { merchant: '拉面', amount: '3000', currency: 'JPY', payer: 'Mia', consumers: ['Mia', 'Zhou'] };
  const running = assistLedgerForm(host([toolCall('fill_expense_form', spoken), say('已记下。')], requests, events),
    { ...base, kind: 'expense', form: null, text: '和周吃拉面3000日元我付的评分', images: [] });
  assert.deepEqual((await running.result).result, { status: 'complete' });
  assert.deepEqual(events.find(e => e.type === 'expense_draft').draft, spoken);
  const prompt = systemText(requests[0]);
  assert.match(prompt, /speech recognition/);
  assert.doesNotMatch(prompt, /photos of its receipt/);
  assert.match(userText(requests[0]), /和周吃拉面3000日元我付的评分/);
});

test('a spoken expense that declares a guest goes back to the model', async () => {
  const requests: any[] = [], events: any[] = [];
  const withGuest = { merchant: '拉面', amount: '3000', currency: 'JPY', payer: 'Mia', guests: ['Lee'], consumers: ['Mia', 'Lee'] };
  await assistLedgerForm(host([toolCall('fill_expense_form', withGuest), say('Lee 不在账本里。')], requests, events),
    { ...base, kind: 'expense', form: null, text: 'Mia 和 Lee 吃拉面 3000', images: [] }).result;
  assert.equal(events.some(e => e.type === 'expense_draft'), false);
  assert.match(JSON.stringify(requests[1].messages.at(-1)), /guest/i);
});
