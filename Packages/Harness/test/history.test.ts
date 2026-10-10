import assert from 'node:assert/strict';
import { test } from 'node:test';
import { historyArguments, chatHistory } from '../src/tools/history.ts';
import type { LedgerReader } from '../src/ports.ts';

test('history arguments reject unknown scope, null limits, invalid calendar dates and mixed cursor/anchor input', () => {
  for (const args of [{ queries: ['x'], scope: 'other' }, { queries: ['x'], limit: null }, { queries: ['x'], from: '2026-02-30T00:00:00Z' },
    { queries: ['x'], from: '2026-10-01T24:00:00Z' }, { queries: ['x'], conversationId: 'someone-else' }, { queries: ['😀'.repeat(201)] }]) {
    assert.throws(() => historyArguments('search', args));
  }
  assert.throws(() => historyArguments('read', { cursor: 'opaque', anchor_message_id: '1' }));
  assert.deepEqual(historyArguments('search', { queries: ['京都 朝食'] }), { scope: 'current', queries: ['京都 朝食'], match: 'any', mode: 'terms', limit: 10 });
  assert.deepEqual(historyArguments('read', { cursor: 'opaque' }), { cursor: 'opaque' });
});

test('history device failures are never converted to empty search results', async () => {
  const reader = { chatHistory: async () => { throw new Error('database unavailable'); } } as unknown as LedgerReader;
  await assert.rejects(chatHistory(reader, 'run', 'search', { queries: ['Kyoto'] }), /database unavailable/);
});
