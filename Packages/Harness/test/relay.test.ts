import assert from 'node:assert/strict';
import test from 'node:test';
import type { Model } from '@earendil-works/pi-ai';
import { normalizeContext } from '@earendil-works/pi-ai/utils/transcript';
import { createRelayStream } from '../src/agent/relay.ts';

test('relayed toolcall deltas carry partially parsed arguments', async () => {
  const wire = [
    { type: 'toolcall_start', contentIndex: 0, block: { type: 'toolCall', id: 'call-1', name: 'propose_expense', arguments: {} } },
    { type: 'toolcall_delta', contentIndex: 0, delta: '{"merchant":"Law' },
    { type: 'toolcall_delta', contentIndex: 0, delta: 'son","amount":"12' },
  ];
  const body = wire.map(event => `data: ${JSON.stringify(event)}\n`).join('');
  const relay = createRelayStream({ url: 'https://relay.invalid', token: 't', runId: 'r', conversationId: 'c', turnId: 'u', timeZone: 'UTC' },
    async () => new Response(body), 'turn');
  const model = { api: 'openai-completions', provider: 'openai', id: 'fixture', maxTokens: 256 } as Model<'openai-completions'>;
  const deltas: unknown[] = [];
  for await (const event of await relay(model, normalizeContext({ messages: [] }))) {
    if (event.type === 'toolcall_delta') deltas.push((event.partial.content[0] as { arguments: unknown }).arguments);
  }
  assert.deepEqual(deltas, [{ merchant: 'Law' }, { merchant: 'Lawson', amount: '12' }]);
});

test('relay requests name the run, conversation and turn instead of an execution lease', async () => {
  let sent: Record<string, unknown> = {};
  let headers: Headers | undefined;
  const relay = createRelayStream({ url: 'https://relay.invalid', token: 't', runId: 'r', conversationId: 'c', turnId: 'u', timeZone: 'Asia/Tokyo', headers: { 'X-Nyatabi-Version': '1.2.3', Authorization: 'wrong' } },
    async (_, init) => { headers = new Headers(init?.headers); sent = JSON.parse(String(init?.body)); return new Response('data: {"type":"done","reason":"stop","message":{"role":"assistant","content":[]}}\n'); }, 'turn');
  const model = { api: 'openai-completions', provider: 'openai', id: 'fixture', maxTokens: 256 } as Model<'openai-completions'>;
  for await (const _ of await relay(model, normalizeContext({ messages: [] }))) {}
  assert.deepEqual([sent.runId, sent.conversationId, sent.turnId, sent.timeZone, sent.kind], ['r', 'c', 'u', 'Asia/Tokyo', 'turn']);
  assert.equal('actorId' in sent || 'epoch' in sent, false);
  assert.equal(headers?.get('X-Nyatabi-Version'), '1.2.3');
  assert.equal(headers?.get('authorization'), 'Bearer t');
});

test('a group run names the group whose shared points may pay for it', async () => {
  const sent: Record<string, unknown>[] = [];
  const done = async (_: unknown, init?: RequestInit) => {
    sent.push(JSON.parse(String(init?.body)));
    return new Response('data: {"type":"done","reason":"stop","message":{"role":"assistant","content":[]}}\n');
  };
  const model = { api: 'openai-completions', provider: 'openai', id: 'fixture', maxTokens: 256 } as Model<'openai-completions'>;
  const transport = { url: 'https://relay.invalid', token: 't', runId: 'r', conversationId: 'c', turnId: 'u', timeZone: 'UTC' };
  for await (const _ of await createRelayStream({ ...transport, poolLedgerId: 'L1' }, done, 'turn')(model, normalizeContext({ messages: [] }))) {}
  for await (const _ of await createRelayStream(transport, done, 'turn')(model, normalizeContext({ messages: [] }))) {}
  assert.equal(sent[0].poolLedgerId, 'L1');
  assert.equal('poolLedgerId' in sent[1], false);
});

test('a finished reply lets the body end instead of cancelling it', async () => {
  let cancelled = false;
  const done = 'data: {"type":"done","reason":"stop","message":{"role":"assistant","content":[]}}\n';
  const body = new ReadableStream<Uint8Array>({
    start(controller) { controller.enqueue(new TextEncoder().encode(done)); setTimeout(() => { if (!cancelled) controller.close(); }, 10); },
    cancel() { cancelled = true; },
  });
  const relay = createRelayStream({ url: 'https://relay.invalid', token: 't', runId: 'r', conversationId: 'c', turnId: 'u', timeZone: 'UTC' },
    async () => new Response(body), 'turn');
  const model = { api: 'openai-completions', provider: 'openai', id: 'fixture', maxTokens: 256 } as Model<'openai-completions'>;
  for await (const _ of await relay(model, normalizeContext({ messages: [] }))) {}
  await new Promise(resolve => setTimeout(resolve, 20));
  assert.equal(cancelled, false);
});

test('a reply cut before done still cancels the body', async () => {
  let cancelled = false;
  const body = new ReadableStream<Uint8Array>({
    start(controller) { controller.enqueue(new TextEncoder().encode('data: not json\n')); },
    cancel() { cancelled = true; },
  });
  const relay = createRelayStream({ url: 'https://relay.invalid', token: 't', runId: 'r', conversationId: 'c', turnId: 'u', timeZone: 'UTC' },
    async () => new Response(body), 'turn');
  const model = { api: 'openai-completions', provider: 'openai', id: 'fixture', maxTokens: 256 } as Model<'openai-completions'>;
  for await (const _ of await relay(model, normalizeContext({ messages: [] }))) {}
  assert.equal(cancelled, true);
});
