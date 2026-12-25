import assert from 'node:assert/strict';
import { test } from 'node:test';
import { locationMiddleware, locationText, type UserLocation } from '../src/context/location.ts';
import type { Contribution } from '../src/ports.ts';
import { getCurrentLocationTool } from '../src/tools/location.ts';
import { searchNearbyPlacesTool } from '../src/tools/nearby.ts';
import type { ToolContext, TurnState } from '../src/tools/support/sceneTool.ts';
import { numberCard, resolvePlaceRefs, startTurnPlaces } from '../src/tools/support/turnPlaces.ts';

const now = Date.now();
const here: UserLocation = { status: 'available', latitude: 35.0037, longitude: 135.7788, accuracyM: 20, capturedAt: now, radiusM: 300, fetchedAt: now,
  nearbyPlaces: [
    { name: 'Arabica', address: '星野町 87-5', latitude: 35.004, longitude: 135.779, distanceM: 30 },
    { name: 'Yasaka', latitude: 35.0045, longitude: 135.78, distanceM: 120 },
  ] };
// Message 3's base; the ramen places were on a search card in message 2, numbered 2 and 3 there.
const refs = { base: 3000, card: 4, earlier: [{ ref: 2, provider: 'apple' as const, placeId: 'apple-ramen', name: 'Kinryu', latitude: 34.669, longitude: 135.502 },
  { ref: 3, provider: 'google' as const, placeId: 'G-kamukura', near: { latitude: 34.668, longitude: 135.501 } }] };
const assembly = (previous: Contribution[] = []) => ({ sessionId: 's', isNewSession: false, isAfterTools: false, conversationId: 'C', userMessageId: 'U',
  previousContributions: previous, history: [] });
const turnOf = (): TurnState => ({ nearbySearched: false, ...startTurnPlaces(refs) });

test('the nearby places a message shows get refs from its own base, after the places on earlier cards', async () => {
  const turn = turnOf();
  const [item] = await locationMiddleware(here, now, 'R3', turn).collect(assembly());
  const text = (item.content[0] as { text: string }).text;
  assert.match(text, /<place ref="3001" name="Arabica"/);
  assert.match(text, /<place ref="3002" name="Yasaka"/);
  assert.deepEqual(turn.places!.map(p => p.ref), [2, 3, 3001, 3002]);
  assert.equal(turn.nextRef, 3003);
});

test('a place from an earlier card is attached by the ref it was shown with', () => {
  const places = resolvePlaceRefs({ plans: [{ place: { name: 'Kinryu', ref: 2 } }, { place: { name: 'Kamukura', ref: 3 } }] }, turnOf());
  assert.deepEqual(places, {
    'plans/0/place': { provider: 'apple', placeId: 'apple-ramen', name: 'Kinryu', latitude: 34.669, longitude: 135.502 },
    'plans/1/place': { provider: 'google', placeId: 'G-kamukura', near: { latitude: 34.668, longitude: 135.501 } },
  });
});

test('unchanged nearby places in a later message keep the refs they were shown with', async () => {
  const first = turnOf();
  const sent = await locationMiddleware(here, now, 'R3', first).collect(assembly());
  const next: TurnState = { nearbySearched: false, ...startTurnPlaces({ base: 4000 }) };
  assert.deepEqual(await locationMiddleware(here, now, 'R4', next).collect(assembly(sent)), []);
  assert.deepEqual(next.places!.map(p => [p.ref, p.name]), [[3001, 'Arabica'], [3002, 'Yasaka']]);
  assert.equal(next.nextRef, 4001);
});

test('earlier places the app cannot attach are left out', () => {
  const { places } = startTurnPlaces({ base: 3000, earlier: [{ ref: 2001, provider: 'apple', name: 'No coordinates' } as never,
    { ref: 2, provider: 'google', placeId: 'G' } as never, { ref: 4005, provider: 'apple', name: 'Past this message', latitude: 1, longitude: 1 }] });
  assert.deepEqual(places, []);
});

test('a place picked on the full map comes numbered at the start of this message, and numbering goes on after it', () => {
  const turn = startTurnPlaces({ base: 3000, earlier: [{ ref: 3001, provider: 'apple', name: 'Dropped pin', latitude: 35, longitude: 135 }] });
  assert.deepEqual(turn.places!.map(p => p.ref), [3001]);
  assert.equal(turn.nextRef, 3002);
});

function context(turn: TurnState, host: Partial<ToolContext['host']>): ToolContext {
  return {
    reader: {} as never, env: { now, actorId: 'A', locale: 'zh-CN', timeZone: 'Asia/Tokyo' },
    conversationId: 'C', runId: 'R', ledgerId: 'L', signal: new AbortController().signal, toolCallId: 't', location: here, host, turn,
  };
}

test('a search card goes on from the conversation\'s card numbers, so what the user sees is what the model cites', async () => {
  const turn = turnOf();
  await locationMiddleware(here, now, 'R3', turn).collect(assembly());
  const google = context(turn, { searchNearby: async () => ({ status: 'ok', backend: 'lite', fetchedAt: now, summary: 'Try [0].', candidates: [
    { placeId: 'G1', name: 'Google Cafe', address: 'somewhere', latitude: 35.004, longitude: 135.779 }] }) });
  const result = await searchNearbyPlacesTool.run!({ query: 'cafe', need: 'recommend' }, google) as { card: string };
  assert.match(JSON.parse(result.card).summary, /Try \[4\]/);
  assert.deepEqual(JSON.parse(result.card).places.map((place: { ref: number }) => place.ref), [4]);
  assert.deepEqual(JSON.parse(result.card).center, { latitude: here.latitude, longitude: here.longitude });
  assert.deepEqual(turn.places!.map(p => p.ref), [2, 3, 3001, 3002, 4]);
  assert.equal(turn.nextCardRef, 5);
  assert.deepEqual({ ...turn.places!.at(-1) }, { ref: 4, provider: 'google', placeId: 'G1', near: { latitude: here.latitude, longitude: here.longitude } });
});

test('get_current_location numbers the places it shows into the list', async () => {
  const turn: TurnState = { nearbySearched: false, ...startTurnPlaces({ base: 5000 }) };
  const ctx = context(turn, { requestLocation: async () => here });
  const first = await getCurrentLocationTool.run!({}, ctx) as { text: string };
  assert.match(first.text, /<place ref="5001" name="Arabica"/);
  const again = await getCurrentLocationTool.run!({}, ctx) as { text: string };
  assert.equal(again.text, first.text);
  assert.deepEqual(turn.places!.map(p => p.ref), [5001, 5002]);
  assert.equal(locationText(here, now, false, []).includes('ref='), false);
});

test('card numbers start over from 1 when the range runs out', () => {
  const turn: TurnState = { nearbySearched: false, ...startTurnPlaces({ base: 3000, card: 998 }) };
  assert.equal(numberCard(turn, first => [first, first + 1, first + 2], refs => refs)[0], 1);
  assert.equal(turn.nextCardRef, 4);
  assert.equal(startTurnPlaces({ base: 3000, card: 5000 }).nextCardRef, 1);
});
