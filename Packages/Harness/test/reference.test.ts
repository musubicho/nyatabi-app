import assert from 'node:assert/strict';
import { test } from 'node:test';

import { ledgerExtras } from '../src/ledger/context.ts';
import type { LedgerReader } from '../src/ports.ts';

function reader(messages: { role: string; text: string }[]): LedgerReader {
  return {
    conversation: async () => ({ id: 'c', ledgerId: null, referenceConversationId: 'home', referenceUntil: '2026-10-01 00:00:00.000' }),
    ledger: async () => null, pendingReceiptIds: async () => [], referenceMessages: async () => messages,
    ledgerFacts: async () => null, activeLedgers: async () => [], profile: async () => null, receipt: async () => null, proposalCards: async () => [],
  };
}

const excerpt = async (messages: { role: string; text: string }[]) =>
  (await ledgerExtras(reader(messages), 'c')).split('只读，仅供参考：\n')[1];

test('reference excerpt keeps whole newest messages within the 4000 character budget', async () => {
  const newestFirst = ['C', 'B', 'A'].map(mark => ({ role: 'user', text: mark + 'x'.repeat(1500) }));
  const text = await excerpt(newestFirst);
  assert.ok(text.startsWith('用户：B') && text.includes('用户：C') && !text.includes('用户：A'));
  assert.ok([...text].length <= 4000);
});

test('reference excerpt truncates a single oversized newest message from the front', async () => {
  const text = await excerpt([{ role: 'assistant', text: '长'.repeat(5000) }]);
  assert.equal([...text].length, 4000);
  assert.ok(text.startsWith('…长'));
});

test('reference excerpt is omitted when there is nothing before the cutoff', async () => {
  assert.equal(await ledgerExtras(reader([]), 'c'), '');
});
