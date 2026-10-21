import assert from 'node:assert/strict';
import { test } from 'node:test';

import { openCapsule } from '../src/capsule.ts';
import type { ModelConfig } from '../src/configuration.ts';
import { type ApplePlaceSearch, chatToolDefinitions, groupCapsule, type GroupMessage } from '../src/index.ts';
import type { LedgerFacts } from '../src/ports.ts';
import { runTurn } from '../src/turn.ts';

const model: ModelConfig = {
  id: 'fixture', name: 'fixture', provider: 'openai', api: 'openai-completions', baseUrl: 'https://fixture.invalid/v1',
  reasoning: false, input: ['text'], contextWindow: 4096, maxTokens: 256, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};
const now = Date.UTC(2026, 9, 22, 12, 0);

function sse(deltas: unknown[], finish = 'stop') {
  const chunks = [...deltas.map(delta => ({ delta, finish_reason: null })), { delta: {}, finish_reason: finish }];
  return new Response(chunks.map(choice => `data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, ...choice }] })}\n\n`).join('') + 'data: [DONE]\n\n',
    { headers: { 'content-type': 'text/event-stream' } });
}
const toolCall = (name: string, args: unknown) =>
  sse([{ tool_calls: [{ index: 0, id: `call-${name}`, type: 'function', function: { name, arguments: JSON.stringify(args) } }] }], 'tool_calls');
const say = (text: string) => sse([{ content: text }]);

const facts: LedgerFacts = {
  ledger: { id: 'L1', name: 'Okinawa', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
    startsOn: '2026-10-22', endsOn: '2026-10-25', timeZone: 'Asia/Tokyo' },
  exchangeRates: [],
  participants: [{ id: 'P1', name: 'Aki', deletedAt: null }],
  members: [{ participantId: 'P1', actorId: 'A1' }],
  places: [{ id: 'PL1', name: 'Kouri Bridge', latitude: 26.69, longitude: 128.02, deletedAt: null }],
  expenses: [], transfers: [],
  plans: [
    { id: 'PN1', ledgerId: 'L1', kind: 'sight', title: 'Kouri Island', placeId: 'PL1', startDate: '2026-10-23', startTime: '14:00', deletedAt: null, canceledAt: null },
    { id: 'PN2', ledgerId: 'L1', kind: 'sight', title: 'Beach walk', placeId: null, startDate: '2026-10-24', startTime: '10:00', deletedAt: null, canceledAt: null },
  ],
};

const trigger: GroupMessage = { id: '3001', senderParticipantId: 'P1', senderName: 'Aki', kind: 'text', body: '@Musubi find an indoor backup for Kouri Island', mentions: ['agent'],
  createdAt: now, isAgent: false };

const found = { status: 'ok', places: [{ name: 'Churaumi Aquarium', address: '424 Ishikawa, Motobu', latitude: 26.694, longitude: 127.878 }] };

function backupTurn(replies: Response[]) {
  const capsule = openCapsule(groupCapsule({ conversationId: 'G1', runId: 'R1', triggerId: trigger.id, timeZone: 'Asia/Tokyo', facts, memories: [], messages: [trigger] }));
  const searches: ApplePlaceSearch[] = [];
  const turn = runTurn({
    store: capsule.store, reader: capsule.reader, emit: () => {}, executionLocation: 'server', cloudEnabled: true,
    fetch: async () => replies.shift()!,
    searchApplePlaces: async (request) => { searches.push(request); return found; },
  }, { runId: 'R1', conversationId: 'G1', scope: { kind: 'group', ledgerId: 'L1', defaultTargetId: null }, recover: true, model, apiKey: 'k',
    env: { now: Date.now(), locale: 'en-US', timeZone: 'Asia/Tokyo', actorId: 'A1' } });
  return { capsule, searches, result: turn.result };
}

const toolText = (capsule: ReturnType<typeof openCapsule>) =>
  capsule.store.transcript.filter(entry => entry.message.role === 'toolResult').map(entry => (entry.message as any).content.map((part: any) => part.text).join(''));

test('the group scene offers an Apple Maps backup search', () => {
  const names = chatToolDefinitions('group', false, false, true).map(tool => tool.name);
  assert.ok(names.includes('find_backup_places'));
});

test('finding a backup searches Apple Maps around the plan and hands back names and addresses', async () => {
  const { capsule, searches, result } = backupTurn([toolCall('find_backup_places', { plan: 'Kouri Island', query: 'aquarium' }), say('Done.')]);
  assert.deepEqual(await result, { status: 'complete' });
  assert.deepEqual(searches, [{ query: 'aquarium', latitude: 26.69, longitude: 128.02, language: 'en-US' }]);
  const text = toolText(capsule)[0]!;
  assert.match(text, /Apple Maps/);
  assert.match(text, /Churaumi Aquarium/);
  assert.match(text, /424 Ishikawa, Motobu/);
});

test('a plan without a place gets no search', async () => {
  const { capsule, searches, result } = backupTurn([toolCall('find_backup_places', { plan: 'Beach walk', query: 'museum' }), say('Which area?')]);
  await result;
  assert.equal(searches.length, 0);
  assert.match(toolText(capsule)[0]!, /no place/);
});
