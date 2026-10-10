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
const bill = { merchant: '鳥貴族', amount: '2750', currency: 'JPY', payer: '我' };
const ok = { kind: 'proposal', targetLedgerId: null };
const check = (args: Record<string, unknown>) => validateTool('propose_expense', { ...bill, ...args }, context);
const items = [{ name: '生ビール', amount: '1100' }, { name: '焼き鳥', amount: '980' }, { name: '枝豆', amount: '420' }];

test('added tax completes the item total and stays inside the bill', async () => {
  assert.deepEqual(await check({ items, added_tax: '250' }), ok);
  assert.deepEqual(await check({ added_tax: '250' }), ok);
  assert.deepEqual(await check({ items }), { error: '项目金额合计与账单总额不符' });
  assert.deepEqual(await check({ items, added_tax: '200' }), { error: '项目金额合计与账单总额不符' });
});

test('included tax cannot exceed the items it is part of', async () => {
  assert.deepEqual(await check({ amount: '2500', items, included_tax: '227' }), ok);
  assert.deepEqual(await check({ amount: '2500', items, included_tax: '2501' }), { error: 'Tax cannot exceed the items' });
  assert.deepEqual(await check({ added_tax: '2000', included_tax: '800' }), { error: 'Tax cannot exceed the items' });
  assert.notDeepEqual(await check({ added_tax: '-5' }), ok);
});

test('the expense schema reads tax and the payment card from the receipt, never cashback', () => {
  const properties = expenseSchema.properties as Record<string, any>;
  assert.deepEqual(properties.payment_method.enum, ['cash', 'card', 'alipay', 'wechat']);
  assert.deepEqual(properties.card_network.enum, ['visa', 'mastercard', 'amex', 'jcb', 'unionpay']);
  for (const key of ['added_tax', 'included_tax', 'card_last4']) assert.equal(properties[key].type, 'string');
  assert.equal(Object.keys(properties).some(key => key.includes('cashback')), false);
});
