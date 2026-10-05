import assert from 'node:assert/strict';
import test from 'node:test';
import type { Model } from '@earendil-works/pi-ai';
import { createRelayStream } from '../src/agent/relay.ts';

test('relayed toolcall deltas carry partially parsed arguments', async () => {
  const wire = [
    { type: 'toolcall_start', contentIndex: 0, block: { type: 'toolCall', id: 'call-1', name: 'propose_expense', arguments: {} } },
    { type: 'toolcall_delta', contentIndex: 0, delta: '{"merchant":"Law' },
    { type: 'toolcall_delta', contentIndex: 0, delta: 'son","amount":"12' },
  ];
  const body = wire.map(event => `data: ${JSON.stringify(event)}\n`).join('');
  const relay = createRelayStream({ url: 'https://relay.invalid', token: 't', runId: 'r', actorId: 'a', epoch: 1 },
    async () => new Response(body), 'turn');
  const model = { api: 'openai-completions', provider: 'openai', id: 'fixture', maxTokens: 256 } as Model<'openai-completions'>;
  const deltas: unknown[] = [];
  for await (const event of await relay(model, { messages: [] })) {
    if (event.type === 'toolcall_delta') deltas.push((event.partial.content[0] as { arguments: unknown }).arguments);
  }
  assert.deepEqual(deltas, [{ merchant: 'Law' }, { merchant: 'Lawson', amount: '12' }]);
});
