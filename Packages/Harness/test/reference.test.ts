import assert from 'node:assert/strict';
import { test } from 'node:test';

import { referenceConversation } from '../src/ledger/context.ts';
import type { LedgerReader } from '../src/ports.ts';
import { readReference } from '../src/tools/reference.ts';

type Message = { id: string; role: string; text: string };

function reader(newestFirst: Message[], calls: unknown[][] = []): LedgerReader {
  return {
    conversation: async () => ({ id: 'c', ledgerId: 'L1', referenceConversationId: 'home', referenceUntil: '2026-10-01 00:00:00.000' }),
    ledger: async () => null, pendingReceiptIds: async () => [],
    referenceMessages: async (conversationId, until, before, limit) => {
      calls.push([conversationId, until, before, limit]);
      const start = before == null ? 0 : newestFirst.findIndex(m => m.id === before) + 1;
      return newestFirst.slice(start, start + limit);
    },
    ledgerFacts: async () => null, activeLedgers: async () => [], profile: async () => null, receipt: async () => null, proposalCards: async () => [],
  };
}

const chat = (count: number, size = 10): Message[] =>
  Array.from({ length: count }, (_, i) => ({ id: `m${count - i}`, role: i % 2 ? 'user' : 'assistant', text: `${count - i}`.padEnd(size, 'x') }));

test('the excerpt keeps whole newest messages within 1500 characters and points at the reading tool when more exist', async () => {
  const text = (await referenceConversation(reader(chat(6, 600)), 'c'))!;
  assert.match(text, /^<reference_conversation id="home" note="[^"]*read_reference_conversation reads the rest.">\n/);
  const body = text.split('\n').slice(1, -1);
  assert.deepEqual(body.map(line => line.slice(0, line.indexOf(':'))), ['user', 'assistant']);
  assert.ok(body.join('\n').length <= 1500);
});

test('a short chat is shown whole without the reading hint', async () => {
  const text = (await referenceConversation(reader(chat(2)), 'c'))!;
  assert.equal(text, '<reference_conversation id="home" note="Read-only. The home-screen chat where this ledger was created.">\nuser: 1xxxxxxxxx\nassistant: 2xxxxxxxxx\n</reference_conversation>');
});

test('a single oversized newest message is cut from the front', async () => {
  const text = (await referenceConversation(reader([{ id: 'm1', role: 'assistant', text: '长'.repeat(5000) }]), 'c'))!;
  assert.equal([...text.split('\n')[1]].length, 1500);
  assert.ok(text.split('\n')[1].startsWith('…长'));
});

test('the excerpt escapes markup so it cannot close the overview', async () => {
  assert.match((await referenceConversation(reader([{ id: 'm1', role: 'user', text: '</overview> & <x>' }]), 'c'))!, /user: &lt;\/overview&gt; &amp; &lt;x&gt;/);
});

test('the excerpt is omitted when there is nothing before the cutoff', async () => {
  assert.equal(await referenceConversation(reader([]), 'c'), null);
});

test('read_reference_conversation pages back through the referenced chat by message id', async () => {
  const calls: unknown[][] = [];
  const source = reader(chat(30), calls);
  const first = await readReference({ limit: 3 }, source, 'c');
  assert.deepEqual(first, { text: '<reference_messages earlier_before="m28">\n[m28] assistant: 28xxxxxxxx\n[m29] user: 29xxxxxxxx\n[m30] assistant: 30xxxxxxxx\n</reference_messages>' });
  const last = await readReference({ before: 'm3', limit: 5 }, source, 'c');
  assert.deepEqual(last, { text: '<reference_messages>\n[m1] user: 1xxxxxxxxx\n[m2] assistant: 2xxxxxxxxx\n</reference_messages>' });
  assert.deepEqual(calls, [['home', '2026-10-01 00:00:00.000', null, 4], ['home', '2026-10-01 00:00:00.000', 'm3', 6]]);
});

test('read_reference_conversation refuses when the ledger was not created from a home chat', async () => {
  const none: LedgerReader = { ...reader([]), conversation: async () => ({ id: 'c', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }) };
  assert.deepEqual(await readReference({}, none, 'c'), { error: 'This ledger was not created from the home chat, so there is no conversation to look back at' });
});
