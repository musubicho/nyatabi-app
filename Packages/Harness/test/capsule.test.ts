import assert from 'node:assert/strict';
import { test } from 'node:test';

import { type CapsuleSnapshot, openCapsule } from '../src/capsule.ts';
import type { ModelConfig } from '../src/configuration.ts';
import { runTurn } from '../src/turn.ts';

const model: ModelConfig = {
  id: 'fixture', name: 'fixture', provider: 'openai', api: 'openai-completions', baseUrl: 'https://fixture.invalid/v1',
  reasoning: false, input: ['text'], contextWindow: 4096, maxTokens: 256, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};
const env = { now: 1_790_600_000_000, locale: 'en-US', timeZone: 'Asia/Tokyo', actorId: 'A1' };

function sse(deltas: unknown[], finish = 'stop') {
  const chunks = [...deltas.map(delta => ({ delta, finish_reason: null })), { delta: {}, finish_reason: finish }];
  return new Response(chunks.map(choice => `data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, ...choice }] })}\n\n`).join('') + 'data: [DONE]\n\n',
    { headers: { 'content-type': 'text/event-stream' } });
}
const toolCall = (name: string, args: unknown) =>
  sse([{ tool_calls: [{ index: 0, id: 'call-1', type: 'function', function: { name, arguments: JSON.stringify(args) } }] }], 'tool_calls');
const say = (text: string) => sse([{ content: text }]);

function snapshot(): CapsuleSnapshot {
  return {
    conversationId: 'C1',
    runs: [{ id: 'R1', userMessageId: 'U1', status: 'running', createdAt: env.now }],
    transcript: [{ id: 'U1', sequence: 1, runId: 'R1', source: null, message: { role: 'user', content: 'Dinner 2400 yen, I paid', timestamp: env.now } }],
    sessions: [], requests: [], executions: [],
    reader: {
      ledgers: { L1: { id: 'L1', name: 'Kyoto', defaultCurrency: 'JPY', startsOn: null, archivedAt: null } },
      facts: { L1: {
        ledger: { id: 'L1', name: 'Kyoto', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null, startsOn: null, endsOn: null },
        exchangeRates: [], participants: [{ id: 'P1', name: 'me', deletedAt: null }], members: [{ participantId: 'P1', actorId: 'A1' }],
        places: [], expenses: [], transfers: [], plans: [],
      } },
      activeLedgers: [], profile: { displayName: 'me' },
      conversations: { C1: { id: 'C1', scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null } },
      references: [], cards: [],
    },
  };
}

// Capsules serve the server's group chat, whose tools are called directly rather than from a repl script.
test('a capsule resumes a turn from its snapshot and records each write for the phone to replay', async () => {
  const capsule = openCapsule(snapshot());
  const replies = [toolCall('propose_expense', { merchant: 'Dinner', amount: '2400', currency: 'JPY', payer: 'me' }), say('Recorded?')];
  const turn = runTurn({ store: capsule.store, reader: capsule.reader, emit: () => {}, fetch: async () => replies.shift()! },
    { runId: 'R1', conversationId: 'C1', scope: { kind: 'group', ledgerId: 'L1', defaultTargetId: null }, recover: true, model, apiKey: 'k', env });
  assert.deepEqual(await turn.result, { status: 'complete' });
  const ops = capsule.store.ops;
  assert.deepEqual(ops.map(op => op.op).filter(op => op !== 'sealContext'), ['checkpoint', 'commitToolExecution', 'checkpoint', 'checkpoint']);
  const commit = ops.find(op => op.op === 'commitToolExecution')!;
  assert.match(commit.proposalId ?? '', /^\d{10,19}$/);
  const toolResult = ops.filter(op => op.op === 'checkpoint')[1];
  assert.ok(toolResult.op === 'checkpoint' && toolResult.payload.includes(commit.proposalId!));
  assert.deepEqual((await capsule.reader.proposalCards('C1')).map(card => [card.id, card.kind, card.state]), [[commit.proposalId, 'proposal', 'pending']]);
});

test('reference messages page from newest to oldest before the given message', async () => {
  const base = snapshot();
  base.reader.references = [
    { id: 'M1', role: 'user', text: 'one', createdAt: 1 }, { id: 'M2', role: 'assistant', text: 'two', createdAt: 2 }, { id: 'M3', role: 'user', text: 'three', createdAt: 3 },
  ];
  const { reader } = openCapsule(base);
  assert.deepEqual((await reader.referenceMessages('R', '2026', null, 2)).map(m => m.id), ['M3', 'M2']);
  assert.deepEqual((await reader.referenceMessages('R', '2026', 'M2', 5)).map(m => m.id), ['M1']);
});

test('entries written in a capsule continue after the highest sequence, not the count', async () => {
  const base = snapshot();
  base.transcript = [{ ...base.transcript[0], sequence: 7 }];
  const { store } = openCapsule(base);
  await store.checkpoint('C1', 'R1', 'R1:1', JSON.stringify({ role: 'assistant', content: [{ type: 'text', text: 'hi' }], stopReason: 'stop', timestamp: 1 }));
  assert.deepEqual(store.transcript.map(entry => entry.sequence), [7, 8]);
});
