import assert from 'node:assert/strict';
import { after, test } from 'node:test';

import type { ModelConfig } from '../src/configuration.ts';
import { proposalCardsText } from '../src/ledger/context.ts';
import type { LedgerReader } from '../src/ports.ts';
import { type HarnessHost, runTurn } from '../src/turn.ts';
import { analysisContext } from './support/analysisFacts.ts';
import { MemoryStore } from './support/memoryStore.ts';
import { quickjsCode } from './support/quickjsCode.ts';

const model: ModelConfig = {
  id: 'fixture', name: 'fixture', provider: 'openai', api: 'openai-completions', baseUrl: 'https://fixture.invalid/v1',
  reasoning: false, input: ['text'], contextWindow: 4096, maxTokens: 256, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};
function sse(deltas: unknown[], finish = 'stop') {
  const chunks = [...deltas.map(delta => ({ delta, finish_reason: null })), { delta: {}, finish_reason: finish }];
  const text = chunks.map(choice => `data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, ...choice }] })}\n\n`).join('') + 'data: [DONE]\n\n';
  return new Response(text, { headers: { 'content-type': 'text/event-stream' } });
}

const quickjs = quickjsCode();
const sessions = new Set<string>();
const code = { ...quickjs, run: (...args: Parameters<typeof quickjs.run>) => { sessions.add(args[0].session); return quickjs.run(...args); } };
after(() => { for (const session of sessions) quickjs.close(session); });

type Ran = { request: unknown; toolCallId: string };
async function turn(scripts: string[], options: { reader?: Partial<LedgerReader>; scope?: 'ledger' | 'home'; reply?: unknown } = {}) {
  const ran: Ran[] = [];
  const store = new MemoryStore('2');
  store.begin('R', 'Can tracking use less battery on the trip?');
  const context = analysisContext();
  const home = options.scope === 'home';
  const reader: LedgerReader = { ...context.reader, appSettings: async () => ({ 'footprint.tripDefault': 'fine', 'footprint.pauseWhenStill': true }),
    // The card's scope comes from the conversation row, as in the app.
    ...(home ? { conversation: async (id: string) => ({ ...(await context.reader.conversation(id)), scope: 'home', ledgerId: null }) } : {}),
    ...options.reader };
  const requests: any[] = [];
  const replies = scripts.map((script, index) =>
    sse([{ tool_calls: [{ index: 0, id: `call-${index + 1}`, type: 'function', function: { name: 'repl', arguments: JSON.stringify({ code: script }) } }] }], 'tool_calls'));
  const host: HarnessHost = {
    store, reader, emit: () => {}, code,
    runOperation: async (request, toolCallId) => { ran.push({ request, toolCallId }); return (options.reply ?? { summary: 'Marked Kyoto done', result: { archived: true }, undo: { restore: 'L1' } }) as never; },
    fetch: async (_url, init) => { requests.push(JSON.parse(String(init?.body))); return replies.shift() ?? sse([{ content: 'Done.' }]); },
  };
  const scope = options.scope === 'home' ? { kind: 'home' as const, ledgerId: null, defaultTargetId: null } : { kind: 'ledger' as const, ledgerId: '1', defaultTargetId: null };
  const result = await runTurn(host, { runId: 'R', conversationId: '2', scope, model, apiKey: 'k', env: context.env, recover: false }).result;
  const texts = store.transcript.filter(e => e.message.role === 'toolResult').map(e => (e.message as any).content?.[0]?.text as string);
  return { store, result, texts, requests, ran };
}

const run = (code: string) => `try { return ${code}; } catch (error) { return 'ERR ' + error.message; }`;

test('a direct operation runs in the app with its checked args, and its message keeps what the app said and how to undo it', async () => {
  const { store, texts, ran } = await turn([run(`tools.run('ledger.markDone', {})`)]);
  assert.equal(ran.length, 1);
  const { call, ...request } = ran[0].request as { call: string };
  assert.deepEqual(request, { id: 'ledger.markDone', args: {}, ledgerId: '1' });
  assert.match(call, /^.+:.+:1$/, 'the call is named by the run and the inner call id, so a rerun script finds it');
  assert.equal(call.split(':').slice(1).join(':'), ran[0].toolCallId);
  const done = store.cards.find(entry => entry.kind === 'operationDone');
  assert.ok(done, texts[0]);
  assert.deepEqual(JSON.parse(done!.payload!), { v: 1, id: 'ledger.markDone', args: {}, summary: 'Marked Kyoto done', result: { archived: true }, undo: { restore: 'L1' } });
});

test('the object form works too, and the app refusing a direct operation reaches the script with nothing stored', async () => {
  const { store, texts } = await turn([run(`tools.run({ id: 'ledger.markDone', args: {} })`)], { reply: { error: 'Only the owner can mark it done.' } });
  assert.match(texts[0], /ERR Only the owner can mark it done\./);
  assert.equal(store.cards.length, 0);
});

test('an operation with its own card tool runs as that tool, with the fixed arguments added', async () => {
  const { store, texts, ran } = await turn([run(`tools.run('ledger.exportExcel', {})`)]);
  assert.equal(ran.length, 0);
  const card = store.cards.find(entry => entry.kind === 'actionProposal');
  assert.ok(card, texts[0]);
  assert.equal(JSON.parse(card!.payload!).action, 'export_excel');
});

test('an open-only operation becomes a one-line card to its screen; one without a screen says how the user does it', async () => {
  const { store } = await turn([run(`tools.run('backup.restore')`)], { scope: 'home' });
  const card = JSON.parse(store.cards.find(entry => entry.kind === 'uiCard')!.payload!);
  assert.equal(card.compact, true);
  assert.match(JSON.stringify(card.tree), /"screen":"settings\.backup"/);
  const { texts } = await turn([run(`tools.run('receipt.scan')`)], { scope: 'home' });
  assert.match(texts[0], /ERR Only the user can do this: The camera button/);
});

test('unknown ids, wrong args and a ledger operation from the home chat are refused with what to fix', async () => {
  assert.match((await turn([run(`tools.run('ledger.teleport', {})`)])).texts[0], /ERR \\"ledger\.teleport\\" is not an operation/);
  assert.match((await turn([run(`tools.run('ledger.markDone', { now: true })`)])).texts[0], /ERR .*now/);
  assert.match((await turn([run(`tools.run('ledger.markDone', {})`)], { scope: 'home' })).texts[0], /ERR ledger\.markDone acts on a ledger/);
});

test('a done ledger refuses changes but still reopens', async () => {
  const done = { ledger: async (id: string) => ({ id, name: 'Kyoto', archivedAt: '2026-12-28' }) } as never;
  assert.match((await turn([run(`tools.run('ledger.markDone', {})`)], { reader: done })).texts[0], /ERR This ledger is completed/);
  const { ran } = await turn([run(`tools.run('ledger.reopen', {})`)], { reader: done });
  assert.deepEqual(ran.map(entry => (entry.request as { id: string }).id), ['ledger.reopen']);
});

test('describe gives an operation its args, or the card function that takes them', async () => {
  const { texts } = await turn([`return [tools.describe('ledger.markDone'), tools.describe('expense.record')].join('\\n=====\\n');`]);
  assert.match(texts[0], /tools\.run\('ledger\.markDone', args: \{\s*\}\)/);
  assert.match(texts[0], /takes the arguments of propose_expense/);
});

test('<cards> says whether a direct operation can still be undone, was undone, and what a confirmed one ran', async () => {
  const card = (state: string, kind = 'operationDone', payload: Record<string, unknown> = { id: 'ledger.markDone', args: {}, summary: 'Marked Kyoto done', undo: { ledger: 'L1' } }) =>
    ({ id: `m-${state}`, kind, state, targetLedgerName: null, payload: JSON.stringify(payload) });
  const text = await proposalCardsText({ proposalCards: async () => [card('pending'), card('dismissed'), card('accepted', 'operationProposal', { id: 'ledger.delete', args: {}, done: { summary: 'Deleted Kyoto' } })] } as never, 'c1');
  assert.match(text!, /m-pending \(done, undo available\): ledger\.markDone: Marked Kyoto done/);
  assert.match(text!, /m-dismissed \(done, undone by the user\)/);
  assert.match(text!, /m-accepted \(operation, accepted\): ledger\.delete \{\}; ran: Deleted Kyoto/);
  assert.doesNotMatch(text!, /L1/, 'the undo record is the app\'s, not the model\'s');
});

test('settings.change gets the settings card checks one by one, and the app gets normalized values', async () => {
  const run = (code: string) => `try { return ${code}; } catch (error) { return 'ERR ' + error.message; }`;
  const home = await turn([run(`tools.run('settings.change', { changes: [{ id: 'ledger.name', value: 'Kyoto' }] })`)], { scope: 'home' });
  assert.match(home.texts[0], /ERR ledger\.name belongs to a ledger/);
  assert.match((await turn([run(`tools.run('settings.change', { changes: [{ id: 'teleport', value: 'true' }] })`)])).texts[0], /ERR Unknown setting/);
  assert.match((await turn([run(`tools.run('settings.change', { changes: [{ id: 'ledger.locked', value: 'true' }] })`)])).texts[0], /ERR ledger\.locked is changed by the user/);
  const { ran } = await turn([run(`tools.run('settings.change', { changes: [{ id: 'ledger.settlementCurrency', value: ' cny ' }] })`)]);
  assert.deepEqual((ran[0].request as { args: unknown }).args, { changes: [{ id: 'ledger.settlementCurrency', value: 'CNY' }] });
});
