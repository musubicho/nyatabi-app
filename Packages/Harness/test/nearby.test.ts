import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { UserLocation } from '../src/context/location.ts';
import { nearbyBackend, type NearbyRequest } from '../src/tools/nearby.ts';
import { toolDefinitions } from '../src/tools/definitions/index.ts';
import { runTurn, type HarnessHost } from '../src/turn.ts';
import { MemoryStore } from './support/memoryStore.ts';

const now = Date.now();
const here: UserLocation = { status: 'available', latitude: 35.0037, longitude: 135.7788, accuracyM: 20, capturedAt: now };
const model = { id: 'fixture', name: 'fixture', provider: 'openai', api: 'openai-completions' as const,
  baseUrl: 'https://fixture.invalid/v1', reasoning: false, input: ['text' as const], contextWindow: 8192, maxTokens: 256,
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } };
const reader: HarnessHost['reader'] = { ledgerFacts: async () => null, activeLedgers: async () => [], ledger: async () => null,
  profile: async () => null, conversation: async () => null,
  chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [] };

function sse(delta: object, finish: string) {
  return new Response(`data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, delta, finish_reason: null }] })}\n\ndata: ${JSON.stringify({ id: 'r', choices: [{ index: 0, delta: {}, finish_reason: finish }] })}\n\ndata: [DONE]\n\n`, { headers: { 'content-type': 'text/event-stream' } });
}
const call = (id: string, name: string, args: object) => sse({ tool_calls: [{ index: 0, id, type: 'function', function: { name, arguments: JSON.stringify(args) } }] }, 'tool_calls');
const say = (text: string) => sse({ content: text }, 'stop');

async function turn(replies: Response[], options: { location?: UserLocation; searchNearby?: HarnessHost['searchNearby']; requestLocation?: HarnessHost['requestLocation'] } = {}) {
  const store = new MemoryStore('C');
  store.begin('R', '附近有什么好吃的', undefined, now);
  const result = await runTurn({ store, reader, emit: () => {}, fetch: async () => replies.shift()!,
    searchNearby: options.searchNearby, requestLocation: options.requestLocation },
  { runId: 'R', conversationId: 'C', scope: { kind: 'home', ledgerId: null, defaultTargetId: null }, model, apiKey: 'k', recover: false,
    location: options.location, env: { now, actorId: 'A', locale: 'zh-CN', timeZone: 'Asia/Tokyo' } }).result;
  assert.deepEqual(result, { status: 'complete' });
  return store.transcript.filter(e => e.message.role === 'toolResult').map(e => JSON.stringify(e.message));
}

test('the backend follows need and hard filters, and a lookup with filters is rejected rather than silently upgraded', () => {
  assert.equal(nearbyBackend({ query: 'convenience store', need: 'lookup' }), 'mapkit');
  assert.equal(nearbyBackend({ query: 'cafe', need: 'recommend' }), 'lite');
  assert.equal(nearbyBackend({ query: 'cafe', need: 'recommend', openNow: false }), 'lite');
  assert.equal(nearbyBackend({ query: 'ramen', need: 'recommend', minRating: 4.5 }), 'places');
  assert.equal(nearbyBackend({ query: 'ramen', need: 'recommend', minReviews: 100 }), 'places');
  assert.equal(nearbyBackend({ query: 'ramen', need: 'recommend', openNow: true }), 'places');
  assert.equal(nearbyBackend({ query: 'ramen', need: 'recommend', sortByRating: true }), 'places');
  assert.throws(() => nearbyBackend({ query: 'ramen', need: 'lookup', minRating: 4 }), /invalid_arguments/);
});

test('every chat kind offers the search, including completed ledgers', () => {
  for (const kind of ['home', 'ledger', 'trip'] as const) {
    assert.ok(toolDefinitions(kind).some(tool => tool.name === 'search_nearby_places'), kind);
    assert.ok(toolDefinitions(kind, true, true).some(tool => tool.name === 'search_nearby_places'), `${kind} read-only`);
  }
});

test('a recommendation search sends the fresh coordinates, locale and backend, and renumbers Lite citations to match the refs', async () => {
  const requests: NearbyRequest[] = [];
  const results = await turn([call('c1', 'search_nearby_places', { query: 'cafe', need: 'recommend' }), say('好')], {
    location: here,
    searchNearby: async request => {
      requests.push(request);
      return { status: 'ok', backend: 'lite', fetchedAt: now, summary: 'Quiet pour-over at [0]; busy lattes at [1].', candidates: [
        { placeId: 'A', name: 'Komori', latitude: 35.0040, longitude: 135.7790, url: 'https://maps.google.com/?cid=1' },
        { placeId: 'B', name: 'Far Roaster', latitude: 35.0300, longitude: 135.7790, url: 'https://maps.google.com/?cid=2' },
      ] };
    },
  });
  assert.equal(requests.length, 1);
  assert.deepEqual({ ...requests[0], capturedAt: undefined }, { backend: 'lite', query: 'cafe', need: 'recommend', latitude: 35.0037,
    longitude: 135.7788, accuracyM: 20, capturedAt: undefined, radiusM: 1000, languageCode: 'zh-CN' });
  const text = results[0];
  assert.match(text, /Quiet pour-over at \[1\]; busy lattes at \[2\]/);
  assert.match(text, /\\"eligible\\":\[1\]/);
  assert.doesNotMatch(text, /\\"ref\\":2[^}]*\\"within_radius\\":true/);
});

test('Lite places keep the positions the server reports, so a dropped place does not shift later citations', async () => {
  const results = await turn([call('c1', 'search_nearby_places', { query: 'cafe', need: 'recommend' }), say('好')], {
    location: here,
    searchNearby: async () => ({ status: 'ok', backend: 'lite', fetchedAt: now, summary: 'Quiet pour-over at [1].', candidates: [
      { ref: 2, placeId: 'A', name: 'Komori', latitude: 35.0040, longitude: 135.7790 },
    ] }),
  });
  assert.match(results[0], /Quiet pour-over at \[2\]/);
  assert.match(results[0], /\\"ref\\":2,\\"name\\":\\"Komori/);
  assert.match(results[0], /\\"eligible\\":\[2\]/);
});

test('a Lite result tells the model the app shows the Google summary verbatim, so the reply only introduces it', async () => {
  const results = await turn([call('c1', 'search_nearby_places', { query: 'cafe', need: 'recommend' }), say('好')], {
    location: here,
    searchNearby: async () => ({ status: 'ok', backend: 'lite', fetchedAt: now, summary: 'Quiet pour-over at [0].', candidates: [
      { placeId: 'A', name: 'Komori', latitude: 35.0040, longitude: 135.7790 },
    ] }),
  });
  assert.match(results[0], /shows this summary and its sources verbatim/);
});

test('Places results are filtered and sorted in code; a missing required field never counts as passing', async () => {
  const results = await turn([call('c1', 'search_nearby_places', { query: 'ramen', need: 'recommend', minRating: 4.5, minReviews: 100, openNow: true, sortByRating: true }), say('好')], {
    location: here,
    searchNearby: async () => ({ status: 'ok', backend: 'places', fetchedAt: now, candidates: [
      { placeId: 'low', name: 'Low', latitude: 35.004, longitude: 135.779, rating: 4.4, reviewCount: 900, openNow: true },
      { placeId: 'few', name: 'Few', latitude: 35.004, longitude: 135.779, rating: 4.9, reviewCount: 99, openNow: true },
      { placeId: 'closed', name: 'Closed', latitude: 35.004, longitude: 135.779, rating: 4.9, reviewCount: 500, openNow: false },
      { placeId: 'unknown', name: 'Unknown hours', latitude: 35.004, longitude: 135.779, rating: 4.9, reviewCount: 500 },
      { placeId: 'good', name: 'Good', latitude: 35.004, longitude: 135.779, rating: 4.6, reviewCount: 120, openNow: true },
      { placeId: 'best', name: 'Best', latitude: 35.004, longitude: 135.779, rating: 4.8, reviewCount: 300, openNow: true },
    ] }),
  });
  const parsed = JSON.parse(JSON.parse(results[0]).content[0].text);
  const byRef = Object.fromEntries(parsed.places.map((p: { ref: number; name: string }) => [p.ref, p.name]));
  assert.deepEqual(parsed.eligible.map((ref: number) => byRef[ref]), ['Best', 'Good']);
});

test('without a fresh location the device is never asked to search', async () => {
  let searches = 0;
  for (const location of [undefined, { ...here, capturedAt: now - 300_001 }, { status: 'denied' } as UserLocation]) {
    const results = await turn([call('c1', 'search_nearby_places', { query: 'cafe', need: 'recommend' }), say('好')], {
      location, searchNearby: async () => { searches++; return { status: 'ok', backend: 'lite', fetchedAt: now, candidates: [] }; },
    });
    assert.match(results[0], /get_current_location/);
  }
  assert.equal(searches, 0);
});

test('a location shared earlier in the same turn is used for the search', async () => {
  const requests: NearbyRequest[] = [];
  await turn([call('c1', 'get_current_location', {}), call('c2', 'search_nearby_places', { query: 'cafe', need: 'lookup' }), say('好')], {
    requestLocation: async () => here,
    searchNearby: async request => { requests.push(request); return { status: 'ok', backend: 'mapkit', fetchedAt: now, candidates: [] }; },
  });
  assert.equal(requests[0]?.latitude, 35.0037);
  assert.equal(requests[0]?.backend, 'mapkit');
});

test('one provider query per turn, contradictory arguments never reach the device, and plan errors are reported without loosening', async () => {
  let searches = 0;
  const searchNearby: HarnessHost['searchNearby'] = async () => { searches++; return { status: 'pro_required' }; };
  const results = await turn([
    call('c1', 'search_nearby_places', { query: 'ramen', need: 'lookup', openNow: true }),
    call('c2', 'search_nearby_places', { query: 'ramen', need: 'recommend', openNow: true }),
    call('c3', 'search_nearby_places', { query: 'ramen', need: 'recommend' }),
    say('好'),
  ], { location: here, searchNearby });
  assert.equal(searches, 1);
  assert.match(results[0], /invalid_arguments/);
  assert.match(results[1], /pro_required/);
  assert.match(results[2], /one nearby search per user message/i);
});

test('the one-search limit resets for each turn', async () => {
  let searches = 0;
  const searchNearby: HarnessHost['searchNearby'] = async () => { searches++; return { status: 'unavailable' }; };
  const search = (id: string) => call(id, 'search_nearby_places', { query: 'cafe', need: 'recommend' });
  const first = await turn([search('c1'), search('c2'), say('好')], { location: here, searchNearby });
  assert.equal(searches, 1);
  assert.match(first[1], /one nearby search per user message/i);
  const second = await turn([search('c1'), say('好')], { location: here, searchNearby });
  assert.equal(searches, 2);
  assert.doesNotMatch(second[0], /one nearby search per user message/i);
});

test('a malformed device response is rejected instead of reaching the model', async () => {
  const results = await turn([call('c1', 'search_nearby_places', { query: 'cafe', need: 'recommend' }), say('好')], {
    location: here,
    searchNearby: async () => ({ status: 'ok', backend: 'lite', fetchedAt: now, candidates: [{ placeId: 'A', name: '<x/>', latitude: 200, longitude: 0 }] }),
  });
  assert.match(results[0], /"isError":true/);
});

test('the outcome carries an app card with place IDs, eligibility, conditions and points that the model text leaves out', async () => {
  const store = new MemoryStore('C');
  store.begin('R', '附近评分 4.5 以上的拉面', undefined, now);
  const replies = [call('c1', 'search_nearby_places', { query: 'ramen', need: 'recommend', minRating: 4.5, sortByRating: true }), say('好')];
  await runTurn({ store, reader, emit: () => {}, fetch: async () => replies.shift()!,
    searchNearby: async () => ({ status: 'ok', backend: 'places', fetchedAt: now, points: { charged: 5, remaining: 95, resetsAt: now + 1000 }, candidates: [
      { placeId: 'low', name: 'Low', latitude: 35.004, longitude: 135.779, rating: 4.2, reviewCount: 10, url: 'https://maps.google.com/?cid=1' },
      { placeId: 'good', name: 'Good', latitude: 35.004, longitude: 135.779, rating: 4.6, reviewCount: 120, url: 'https://maps.google.com/?cid=2' },
      { placeId: 'best', name: 'Best', latitude: 35.004, longitude: 135.779, rating: 4.9, reviewCount: 300, url: 'https://maps.google.com/?cid=3' },
    ] }) },
  { runId: 'R', conversationId: 'C', scope: { kind: 'home', ledgerId: null, defaultTargetId: null }, model, apiKey: 'k', recover: false,
    location: here, env: { now, actorId: 'A', locale: 'zh-CN', timeZone: 'Asia/Tokyo' } }).result;
  const commit = store.ops.find(op => op.op === 'commitToolExecution');
  assert.ok(commit?.op === 'commitToolExecution' && 'text' in commit.commit.outcome);
  const outcome = commit.commit.outcome as { text: string; card?: string };
  const card = JSON.parse(outcome.card!);
  assert.equal(card.status, 'ok');
  assert.equal(card.backend, 'places');
  assert.equal(card.query, 'ramen');
  assert.deepEqual(card.eligible, [3, 2]);
  assert.deepEqual(card.places.map((p: { ref: number; placeId: string }) => [p.ref, p.placeId]), [[1, 'low'], [2, 'good'], [3, 'best']]);
  assert.equal(card.places[2].url, 'https://maps.google.com/?cid=3');
  assert.deepEqual(card.conditions, { minRating: 4.5, sortByRating: true });
  assert.deepEqual(card.points, { charged: 5, remaining: 95, resetsAt: now + 1000 });
  assert.doesNotMatch(outcome.text, /cid=|placeId|remaining/);
});

test('a plan refusal still gives the app a card to explain it', async () => {
  const store = new MemoryStore('C');
  store.begin('R', '开着的拉面', undefined, now);
  const replies = [call('c1', 'search_nearby_places', { query: 'ramen', need: 'recommend', openNow: true }), say('好')];
  await runTurn({ store, reader, emit: () => {}, fetch: async () => replies.shift()!,
    searchNearby: async () => ({ status: 'quota_exceeded', remaining: 4, resetsAt: now + 1000 }) },
  { runId: 'R', conversationId: 'C', scope: { kind: 'home', ledgerId: null, defaultTargetId: null }, model, apiKey: 'k', recover: false,
    location: here, env: { now, actorId: 'A', locale: 'zh-CN', timeZone: 'Asia/Tokyo' } }).result;
  const commit = store.ops.find(op => op.op === 'commitToolExecution');
  assert.ok(commit?.op === 'commitToolExecution');
  assert.deepEqual(JSON.parse((commit.commit.outcome as { card?: string }).card!), { status: 'quota_exceeded', backend: 'places', query: 'ramen', remaining: 4,
    resetsAt: now + 1000, conditions: { openNow: true } });
});

test('a search paused on the server runs on the device after a resume, using the location the device sends again', async () => {
  const store = new MemoryStore('C');
  store.begin('R', '附近有什么好吃的', undefined, now);
  const request = { runId: 'R', conversationId: 'C', scope: { kind: 'home' as const, ledgerId: null, defaultTargetId: null }, model, apiKey: 'k', recover: false,
    location: here, env: { now, actorId: 'A', locale: 'zh-CN', timeZone: 'Asia/Tokyo' } };
  const replies = [call('c1', 'search_nearby_places', { query: 'cafe', need: 'recommend' }), say('好')];
  const paused = await runTurn({ store, reader, emit: () => {}, fetch: async () => replies.shift()!, executionLocation: 'server', cloudEnabled: true }, request).result;
  assert.equal(paused.status, 'requires_execution_location');
  const searched: NearbyRequest[] = [];
  const resumed = await runTurn({ store, reader, emit: () => {}, fetch: async () => replies.shift()!, executionLocation: 'client', cloudEnabled: true,
    searchNearby: async nearby => { searched.push(nearby); return { status: 'ok', backend: 'lite', fetchedAt: now, candidates: [] }; } },
  { ...request, recover: true }).result;
  assert.deepEqual(resumed, { status: 'complete' });
  assert.equal(searched.length, 1);
  assert.equal(searched[0].latitude, here.latitude);
  const locations = (index: number) => JSON.stringify(store.requests.at(index)?.contributions).split('user_location').length - 1;
  assert.ok(store.requests.length > 1 && locations(0) > 0);
  assert.equal(locations(-1), locations(0));
});
