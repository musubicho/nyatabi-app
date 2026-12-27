import assert from 'node:assert/strict';
import { test } from 'node:test';

import { openCapsule } from '../src/capsule.ts';
import type { ModelConfig } from '../src/configuration.ts';
import { chatToolDefinitions, groupCapsule, type GroupMessage, groupMessageText, groupReply, isMessageLabel, pollPlacesOf, type NearbyRequest } from '../src/index.ts';
import type { LedgerFacts } from '../src/ports.ts';
import { chatFunctions, chatSystemPrompt } from '../src/scenes/index.ts';
import { runTurn } from '../src/turn.ts';

const model: ModelConfig = {
  id: 'fixture', name: 'fixture', provider: 'openai', api: 'openai-completions', baseUrl: 'https://fixture.invalid/v1',
  reasoning: false, input: ['text'], contextWindow: 4096, maxTokens: 256, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};
const now = Date.UTC(2026, 9, 18, 10, 0);
const env = { now, locale: 'en-US', timeZone: 'Asia/Tokyo', actorId: 'A1' };

function sse(deltas: unknown[], finish = 'stop') {
  const chunks = [...deltas.map(delta => ({ delta, finish_reason: null })), { delta: {}, finish_reason: finish }];
  return new Response(chunks.map(choice => `data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, ...choice }] })}\n\n`).join('') + 'data: [DONE]\n\n',
    { headers: { 'content-type': 'text/event-stream' } });
}
const toolCall = (name: string, args: unknown) =>
  sse([{ tool_calls: [{ index: 0, id: `call-${name}`, type: 'function', function: { name, arguments: JSON.stringify(args) } }] }], 'tool_calls');
const say = (text: string) => sse([{ content: text }]);

const facts: LedgerFacts = {
  ledger: { id: 'L1', name: 'Kyoto', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
    startsOn: '2026-10-14', endsOn: '2026-10-20', timeZone: 'Asia/Tokyo' },
  exchangeRates: [],
  participants: [{ id: 'P1', name: 'Aki', deletedAt: null }, { id: 'P2', name: 'Ben', deletedAt: null }],
  members: [{ participantId: 'P1', actorId: 'A1' }, { participantId: 'P2', actorId: 'A2' }],
  places: [], expenses: [], transfers: [], plans: [],
};

const trigger: GroupMessage = { id: '2001', senderParticipantId: 'P1', senderName: 'Aki', kind: 'text', body: '@Musubi poll for dinner please', mentions: ['agent'],
  createdAt: now, isAgent: false };

const places = {
  status: 'ok', backend: 'places', fetchedAt: now,
  candidates: [
    { placeId: 'ChIJramen', name: 'Menya Hinata', latitude: 35.0031, longitude: 135.7681, rating: 4.4, openNow: true },
    { placeId: 'ChIJyaki', name: 'Tori Yoshi', latitude: 35.0042, longitude: 135.7690, rating: 4.2, openNow: true },
    { placeId: 'ChIJfar', name: 'Far Away', latitude: 35.1, longitude: 135.9, openNow: true },
  ],
};

function pollTurn(replies: Response[], host: { location?: unknown; nearby?: unknown; on?: 'client' | 'server' } = {}) {
  const snapshot = groupCapsule({ conversationId: 'G1', runId: 'R1', triggerId: trigger.id, timeZone: 'Asia/Tokyo', facts, memories: [], messages: [trigger] });
  const capsule = openCapsule(snapshot);
  const searches: NearbyRequest[] = [];
  const bodies: any[] = [];
  const turn = runTurn({
    store: capsule.store, reader: capsule.reader, emit: () => {}, executionLocation: host.on ?? 'server', cloudEnabled: true,
    fetch: async (_url, init) => { bodies.push(JSON.parse(String(init?.body))); return replies.shift()!; },
    requestLocation: async () => (host.location ?? { status: 'available', latitude: 35.0036, longitude: 135.7685, accuracyM: 20, capturedAt: Date.now() - 60_000 }) as never,
    searchNearby: async (request) => { searches.push(request); return host.nearby ?? places; },
  }, { runId: 'R1', conversationId: 'G1', scope: { kind: 'group', ledgerId: 'L1', defaultTargetId: null }, recover: true, model, apiKey: 'k', env: { ...env, now: Date.now() } });
  return { capsule, searches, bodies, result: turn.result };
}

const toolResults = (capsule: ReturnType<typeof openCapsule>) =>
  capsule.store.transcript.filter(entry => entry.message.role === 'toolResult').map(entry => entry.message as any);

test('the group scene offers poll tools on the server and no longer refuses nearby requests outright', () => {
  const names = chatToolDefinitions('group', false, false, true).map(tool => tool.name);
  for (const name of ['find_poll_places', 'propose_poll', 'add_poll_places']) assert.ok(names.includes(name), name);
  assert.ok(chatToolDefinitions('group', false, false, true).every(tool => tool.execution !== 'client'));
  assert.ok(!chatToolDefinitions('group', false, true, true).some(tool => tool.name === 'propose_poll'));
  const prompt = chatSystemPrompt('group', true, false, false, true);
  assert.ok(!prompt.includes('You cannot search places near anyone here'));
  assert.match(prompt, /propose_poll/);
  assert.match(prompt, /Never write place names/);
});

test('finding poll places searches open places near the asker and lists them by placeId', async () => {
  const { capsule, searches, result } = pollTurn([toolCall('find_poll_places', { query: 'dinner' }), say('Done.')]);
  assert.deepEqual(await result, { status: 'complete' });
  assert.equal(searches.length, 1);
  assert.equal(searches[0].backend, 'places');
  assert.equal(searches[0].openNow, true);
  const [found] = toolResults(capsule);
  assert.equal(found.isError, false);
  const payload = JSON.parse(found.content[0].text);
  assert.deepEqual(payload.places.map((place: { placeId: string }) => place.placeId), ['ChIJramen', 'ChIJyaki']);
  assert.match(payload.note, /placeId/);
  assert.deepEqual(pollPlacesOf(capsule.store, 'R1'), [{ placeId: 'ChIJramen', name: 'Menya Hinata' }, { placeId: 'ChIJyaki', name: 'Tori Yoshi' }]);
});

test('a group turn on the phone posts its poll with only the places it found, and no place names anywhere', async () => {
  const { capsule, result } = pollTurn([
    toolCall('find_poll_places', { query: 'dinner' }),
    toolCall('propose_poll', { question: 'Menya Hinata or yakitori?', multi: true, closesInMinutes: 30,
      options: [{ placeId: 'ChIJramen' }, { placeId: 'ChIJyaki' }, { placeId: 'ChIJinvented' }, { text: 'Menya Hinata again' }, { text: 'Convenience store' }] }),
    say('Menya Hinata is closest.<next/>Vote below.'),
  ], { on: 'client' });
  assert.deepEqual(await result, { status: 'complete' });
  const rows = groupReply(capsule.store, 'R1', 'en-US');
  assert.deepEqual(rows.map(row => row.kind), ['poll', 'text', 'text']);
  const [poll, first, second] = rows;
  assert.deepEqual(poll.kind === 'poll' && poll.poll, { question: 'this place or yakitori?', multi: true, closesInMinutes: 30,
    options: [{ place: { provider: 'google', placeId: 'ChIJramen' } }, { place: { provider: 'google', placeId: 'ChIJyaki' } }, { text: 'Convenience store' }] });
  assert.deepEqual([first, second].map(row => row.kind === 'text' && row.body), ['this place is closest.', 'Vote below.']);
  assert.equal(poll.id, capsule.store.cards[0].id);
});

test('finding poll places without a shared location or without Pro tells the model to make a text poll', async () => {
  const away = pollTurn([toolCall('find_poll_places', { query: 'dinner' }), say('Where are you?')], { location: { status: 'unavailable' } });
  await away.result;
  assert.match(toolResults(away.capsule)[0].content[0].text, /No shared location/);
  assert.equal(away.searches.length, 0);
  const free = pollTurn([toolCall('find_poll_places', { query: 'dinner' }), say('ok')], { nearby: { status: 'pro_required' } });
  await free.result;
  assert.match(toolResults(free.capsule)[0].content[0].text, /text options/);
});

test('a poll card needs a question, two to eight options of text or placeId, and a 10 minute to 24 hour deadline', async () => {
  const valid = { question: 'Dinner?', multi: true, closesInMinutes: 30, options: [{ text: 'Ramen' }, { placeId: 'ChIJyaki' }] };
  const { capsule, result } = pollTurn([
    toolCall('propose_poll', { ...valid, options: [{ text: 'Ramen' }] }),
    toolCall('propose_poll', { ...valid, closesInMinutes: 5 }),
    toolCall('propose_poll', { ...valid, options: [{ text: 'Ramen' }, {}] }),
    toolCall('propose_poll', valid),
    say('Vote here.'),
  ]);
  assert.deepEqual(await result, { status: 'complete' });
  assert.deepEqual(toolResults(capsule).map(r => r.isError || /error/.test(r.content[0].text)), [true, true, true, false]);
  assert.deepEqual(capsule.store.cards.map(card => card.kind), ['poll']);
});

test('poll messages read as labels in the transcript with their options, votes and result', () => {
  const poll: GroupMessage = {
    id: '1500', senderParticipantId: 'P2', senderName: 'Ben', kind: 'poll', body: 'Dinner?', createdAt: now - 1000, isAgent: false,
    poll: { question: 'Dinner?', status: 'closed', options: [{ id: 'o1', text: 'Ramen', pointName: 'Ichiran Shibuya' }, { id: 'o2', placeId: 'ChIJyaki' }], votes: { o1: ['P1', 'P2'] }, winner: 'o1' },
  };
  const text = groupMessageText(poll, new Map([['P1', 'Aki'], ['P2', 'Ben']]));
  assert.equal(text, '[Poll 1500, closed] Dinner? | o1 Ramen (at Ichiran Shibuya): Aki, Ben (winner) | o2 place ChIJyaki: no votes');
  assert.ok(isMessageLabel('[Poll 1500, open] Dinner?'));
});

test('a group expense can point at the closed poll and option it came from', async () => {
  const definition = chatToolDefinitions('group', false, false, true).find(tool => tool.name === 'propose_expense')!;
  assert.deepEqual((definition.parameters as any).properties.fromPoll.required, ['messageId', 'optionId']);
  assert.ok(!(chatFunctions('trip', false, false, true).find(tool => tool.definition.name === 'propose_expense')!.definition.parameters as any).properties.fromPoll);
  const { capsule, result } = pollTurn([
    toolCall('propose_expense', { merchant: 'Dinner', amount: '6240', currency: 'JPY', payer: 'Aki', fromPoll: { messageId: '1500', optionId: 'o1' } }),
    say('Card is ready.'),
  ]);
  assert.deepEqual(await result, { status: 'complete' });
  assert.deepEqual(capsule.store.cards.map(card => card.kind), ['proposal']);
  assert.match(capsule.store.cards[0].payload ?? '', /"fromPoll":\{"messageId":"1500","optionId":"o1"\}/);
});

test('a group turn can carry what the asker tapped as a request on the trigger line', () => {
  const snapshot = groupCapsule({ conversationId: 'G1', runId: 'R1', triggerId: trigger.id, timeZone: 'Asia/Tokyo', facts, memories: [], messages: [trigger],
    request: 'Post a poll to help them decide.' });
  const last = snapshot.transcript.at(-1)!.message as { content: Array<{ text: string }> };
  assert.match(last.content[0].text, /poll for dinner please\n<request>Post a poll to help them decide\.<\/request>$/);
});
