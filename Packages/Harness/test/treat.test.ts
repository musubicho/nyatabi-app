import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { LedgerFacts, LedgerReader, Row } from '../src/ports.ts';
import { expenseSchema } from '../src/tools/definitions/index.ts';
import { validateTool } from '../src/tools/validate.ts';

const env = { actorId: 'A1', now: Date.parse('2026-10-02T12:00:00+09:00'), locale: 'zh-CN', timeZone: 'Asia/Tokyo' };
const participants: Row[] = [
  { id: 'P1', name: '我', isGuest: 0 }, { id: 'P2', name: '小周', isGuest: 0 },
  { id: 'P3', name: '小林', isGuest: 0 }, { id: 'P4', name: '阿雨', isGuest: 0 },
];
const ledger = { id: 'L1', name: '冲绳', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null,
  archivedAt: null, startsOn: '2026-10-01', endsOn: '2026-10-05', timeZone: 'Asia/Tokyo' };
const facts: LedgerFacts = { ledger, participants, members: [{ actorId: 'A1', participantId: 'P1' }],
  exchangeRates: [], places: [], expenses: [], transfers: [], plans: [] };
const reader: LedgerReader = {
  ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger,
  profile: async () => ({ displayName: '我' }), conversation: async () => ({ id: 'C1', scope: 'ledger', ledgerId: 'L1' }),
  pendingReceiptIds: async () => [], receipt: async () => null, chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
};
const context = { reader, env, conversationId: 'C1' };
const bill = { merchant: '鳥貴族', amount: '9600', currency: 'JPY', payer: '我' };
const ok = { kind: 'proposal', targetLedgerId: null };
const invalid = { error: 'treat.by and every name in treat.for must share this line; treat.for cannot include treat.by or be empty' };
const check = (args: Record<string, unknown>) => validateTool('propose_expense', { ...bill, ...args }, context);

test('treat accepts a treater and optional treated people who share the line', async () => {
  assert.deepEqual(await check({ treat: { by: '小周' } }), ok);
  assert.deepEqual(await check({ treat: { by: '我', for: ['小林'] } }), ok);
  assert.deepEqual(await check({ amount: '12000', items: [
    { name: '生啤', amount: '2400', treat: { by: '我' } }, { name: '烤串', amount: '9600' },
  ] }), ok);
});

test('treat rejects people outside the line, self-treating, empty lists and shares', async () => {
  assert.deepEqual(await check({ consumers: ['我', '小林'], treat: { by: '小周' } }), invalid);
  assert.deepEqual(await check({ consumers: ['我', '小林'], treat: { by: '我', for: ['阿雨'] } }), invalid);
  assert.deepEqual(await check({ treat: { by: '我', for: ['我'] } }), invalid);
  assert.deepEqual(await check({ treat: { by: '我', for: [] } }), invalid);
  assert.deepEqual(await check({ consumers: ['我'], treat: { by: '我' } }), invalid);
  assert.deepEqual(await check({ shares: [{ member: '我', amount: '9600' }], treat: { by: '我' } }), invalid);
  assert.deepEqual(await check({ treat: { by: '小王' } }), { error: '找不到成员「小王」' });
});

test('the expense schema exposes treat on the bill and on items', () => {
  const properties = expenseSchema.properties as Record<string, any>;
  assert.deepEqual(properties.treat.required, ['by']);
  assert.deepEqual(Object.keys(properties.treat.properties).sort(), ['by', 'for']);
  assert.deepEqual(properties.items.items.properties.treat, properties.treat);
});

test('a free gift keeps a zero line; the bill total still has to be positive', async () => {
  assert.deepEqual(await check({ items: [{ name: '焼鳥', amount: '9600' }, { name: 'おまけ', amount: '0' }] }), ok);
  assert.notDeepEqual(await check({ amount: '0', items: [{ name: 'おまけ', amount: '0' }] }), ok);
});
