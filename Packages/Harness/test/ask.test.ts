import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { UserLocation } from '../src/context/location.ts';
import { askDateTool, askPeopleTool, askPlaceTool } from '../src/tools/ask.ts';
import { searchNearbyPlacesTool } from '../src/tools/nearby.ts';
import type { ToolContext } from '../src/tools/support/sceneTool.ts';
import { toolDefinitions } from '../src/scenes/index.ts';
import { runTurn, type HarnessHost } from '../src/turn.ts';
import { MemoryStore } from './support/memoryStore.ts';

const now = Date.now();
const here: UserLocation = { status: 'available', latitude: 35.0037, longitude: 135.7788, accuracyM: 20, capturedAt: now };
const participants = [
  { id: 'P1', name: '我', deletedAt: null }, { id: 'P2', name: '百合', deletedAt: null },
  { id: 'P3', name: '阿猫', deletedAt: null }, { id: 'P4', name: 'Gone', deletedAt: '2026-01-01' },
];

function context(searchNearby?: ToolContext['host']['searchNearby']): ToolContext {
  return {
    reader: { ledgerFacts: async (id: string) => id === 'L' ? { ledger: { id: 'L' }, exchangeRates: [], participants, members: [], places: [], expenses: [], transfers: [], plans: [] } : null,
      activeLedgers: async () => [], ledger: async () => null, profile: async () => null, conversation: async () => null,
      chatHistory: async () => ({}), referenceMessages: async () => [], proposalCards: async () => [] } as never,
    env: { now, actorId: 'A', locale: 'zh-CN', timeZone: 'Asia/Tokyo' },
    conversationId: 'C', runId: 'R', ledgerId: 'L', signal: new AbortController().signal, toolCallId: 't', location: here,
    host: { searchNearby }, turn: { nearbySearched: false },
  };
}

const apple = async () => ({ status: 'ok', backend: 'mapkit', fetchedAt: now, candidates: [
  { placeId: 'A', name: '% Arabica 京都东山', address: '京都市东山区星野町 87-5', latitude: 35.0040, longitude: 135.7790 },
  { placeId: 'B', name: '八坂之塔', address: '京都市东山区八坂上町 388', latitude: 35.0045, longitude: 135.7800 },
  { placeId: 'C', name: 'Far Away', latitude: 35.0400, longitude: 135.7800 },
] });

async function run(tool: typeof askPlaceTool, args: unknown, ctx: ToolContext) {
  try { await tool.validate?.(args, ctx); } catch (error) { return { error: (error as Error).message }; }
  return await tool.run!(args, ctx) as { text?: string; card?: string; error?: string };
}

test('a place card carries the Apple Maps places the turn found, by ref, and tells the model to stop', async () => {
  const ctx = context(apple);
  await searchNearbyPlacesTool.run!({ query: 'cafe', need: 'lookup' }, ctx);
  const result = await run(askPlaceTool, { question: '你现在在哪？', refs: [2, 1] }, ctx);
  assert.equal(result.error, undefined);
  const card = JSON.parse(result.card!);
  assert.equal(card.scene, 'place');
  assert.equal(card.question, '你现在在哪？');
  assert.deepEqual(card.places.map((p: { ref: number; placeId: string }) => [p.ref, p.placeId]), [[2, 'B'], [1, 'A']]);
  assert.equal(card.places[1].address, '京都市东山区星野町 87-5');
  assert.equal(typeof card.places[1].distanceM, 'number');
  assert.deepEqual(card.center, { latitude: here.latitude, longitude: here.longitude });
  assert.match(result.text!, /End your reply here/);
});

test('a place card needs this turn\'s Apple Maps lookup, and only refs from it', async () => {
  assert.match((await run(askPlaceTool, { question: 'Where?', refs: [1, 2] }, context(apple))).error!, /search_nearby_places/);
  const google = context(async () => ({ status: 'ok', backend: 'lite', fetchedAt: now, summary: 'x', candidates: [
    { placeId: 'A', name: 'A', latitude: 35.004, longitude: 135.779 }, { placeId: 'B', name: 'B', latitude: 35.0041, longitude: 135.779 }] }));
  await searchNearbyPlacesTool.run!({ query: 'cafe', need: 'recommend' }, google);
  // Only one search runs per message, so after a Google search the card is out of reach: ask in text rather than search again.
  const afterGoogle = (await run(askPlaceTool, { question: 'Where?', refs: [1, 2] }, google)).error!;
  assert.match(afterGoogle, /ask in text/);
  assert.doesNotMatch(afterGoogle, /Search again with|Call search_nearby_places/);
  const ctx = context(apple);
  await searchNearbyPlacesTool.run!({ query: 'cafe', need: 'lookup' }, ctx);
  assert.match((await run(askPlaceTool, { question: 'Where?', refs: [1, 9] }, ctx)).error!, /9/);
  // C is 4 km away, outside the search radius: not a place the user can be at.
  assert.match((await run(askPlaceTool, { question: 'Where?', refs: [1, 3] }, ctx)).error!, /3/);
  assert.ok((await run(askPlaceTool, { question: 'Where?', refs: [1] }, ctx)).error);
  assert.ok((await run(askPlaceTool, { question: 'Where?', refs: [1, 1] }, ctx)).error);
});

test('a date card keeps 2 to 7 distinct real dates in the order given', async () => {
  const ok = await run(askDateTool, { question: '是哪天？', dates: ['2026-11-21', '2026-11-20'] }, context());
  assert.deepEqual(JSON.parse(ok.card!), { scene: 'date', question: '是哪天？', dates: ['2026-11-21', '2026-11-20'] });
  assert.match(ok.text!, /End your reply here/);
  assert.ok((await run(askDateTool, { question: '?', dates: ['2026-11-21'] }, context())).error);
  assert.ok((await run(askDateTool, { question: '?', dates: ['2026-11-21', '2026-11-21'] }, context())).error);
  assert.ok((await run(askDateTool, { question: '?', dates: ['2026-02-30', '2026-11-21'] }, context())).error);
});

test('a people card resolves member names to ids, preselects a subset and refuses removed or unknown members', async () => {
  const ok = await run(askPeopleTool, { question: '和谁分？', participants: ['我', '百合', '阿猫'], preselected: ['我', '百合'] }, context());
  assert.deepEqual(JSON.parse(ok.card!), { scene: 'people', question: '和谁分？',
    people: [{ id: 'P1', name: '我' }, { id: 'P2', name: '百合' }, { id: 'P3', name: '阿猫' }], preselected: ['P1', 'P2'] });
  assert.ok((await run(askPeopleTool, { question: '?', participants: ['我', 'Gone'] }, context())).error);
  assert.ok((await run(askPeopleTool, { question: '?', participants: ['我', 'Nobody'] }, context())).error);
  assert.ok((await run(askPeopleTool, { question: '?', participants: ['我', '百合'], preselected: ['阿猫'] }, context())).error);
  assert.ok((await run(askPeopleTool, { question: '?', participants: ['我', '百合'] }, { ...context(), ledgerId: null })).error);
});

test('home offers the place and date cards; ledgers and trips also offer the people card, read-only included', () => {
  const names = (kind: 'home' | 'ledger' | 'trip', readOnly = false) => toolDefinitions(kind, true, readOnly, true).map(tool => tool.name);
  for (const readOnly of [false, true]) {
    assert.deepEqual(['ask_place', 'ask_date', 'ask_people'].filter(name => names('home', readOnly).includes(name)), ['ask_place', 'ask_date']);
    for (const kind of ['ledger', 'trip'] as const) {
      assert.deepEqual(['ask_place', 'ask_date', 'ask_people'].filter(name => names(kind, readOnly).includes(name)), ['ask_place', 'ask_date', 'ask_people']);
    }
  }
});

const fixture = { id: 'fixture', name: 'fixture', provider: 'openai', api: 'openai-completions' as const,
  baseUrl: 'https://fixture.invalid/v1', reasoning: false, input: ['text' as const], contextWindow: 8192, maxTokens: 256,
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } };
function sse(delta: object, finish: string) {
  return new Response(`data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, delta, finish_reason: null }] })}\n\ndata: ${JSON.stringify({ id: 'r', choices: [{ index: 0, delta: {}, finish_reason: finish }] })}\n\ndata: [DONE]\n\n`, { headers: { 'content-type': 'text/event-stream' } });
}
const toolCall = (id: string, name: string, args: object) => sse({ content: 'Which day?', tool_calls: [{ index: 0, id, type: 'function', function: { name, arguments: JSON.stringify(args) } }] }, 'tool_calls');
const say = (text: string) => sse({ content: text }, 'stop');

async function askTurn(replies: Response[]) {
  const store = new MemoryStore('C');
  store.begin('R', 'coffee 680 yen, day one or two?', undefined, now);
  let requests = 0;
  const reader = { ...context().reader, ledger: async () => null } as HarnessHost['reader'];
  const result = await runTurn({ store, reader, emit: () => {}, fetch: async () => { requests += 1; return replies.shift()!; } },
    { runId: 'R', conversationId: 'C', scope: { kind: 'home', ledgerId: null, defaultTargetId: null }, model: fixture, apiKey: 'k', recover: false,
      env: { now, actorId: 'A', locale: 'en-US', timeZone: 'Asia/Tokyo' } }).result;
  return { result, requests, last: store.transcript.at(-1)?.message };
}

test('a shown card ends the turn, so the model cannot write on or repeat the options', async () => {
  const shown = await askTurn([toolCall('c1', 'ask_date', { question: 'Which day?', dates: ['2026-11-20', '2026-11-21'] }), say('Pick 11/20 or 11/21 on the card.')]);
  assert.deepEqual(shown.result, { status: 'complete' });
  assert.equal(shown.requests, 1);
  assert.equal(shown.last?.role, 'toolResult');
});

test('a rejected card does not end the turn, so the model can recover', async () => {
  const rejected = await askTurn([toolCall('c1', 'ask_date', { question: 'Which day?', dates: ['2026-11-20'] }), say('Was it the 20th?')]);
  assert.deepEqual(rejected.result, { status: 'complete' });
  assert.equal(rejected.requests, 2);
  assert.equal(rejected.last?.role, 'assistant');
});
