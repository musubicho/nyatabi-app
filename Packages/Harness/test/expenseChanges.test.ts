import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { ExpenseRows, LedgerFacts, LedgerReader, Row } from '../src/ports.ts';
import { validateTool } from './support/validateTool.ts';

const env = { actorId: 'A1', now: Date.parse('2026-12-25T12:00:00+09:00'), locale: 'zh-CN', timeZone: 'Asia/Tokyo' };

function bill(id: string, payer: string, amount: string, method: string | null = null): ExpenseRows {
  return {
    expense: { id, ledgerId: 'L1', merchant: '一兰', currency: 'JPY', category: 'food', occurredAt: '2026-12-24 03:40:00.000', timeZone: 'Asia/Tokyo', version: '2', deletedAt: null },
    lines: [{ id: `${id}1`, expenseId: id, kind: 'item', name: '拉面', amountMinor: amount, quantity: '1', sortOrder: '0', splitRule: 'weighted' }],
    consumers: [{ lineId: `${id}1`, participantId: 'P1', weight: '1' }, { lineId: `${id}1`, participantId: 'P2', weight: '1' }],
    payments: [{ expenseId: id, participantId: payer, amountMinor: amount, method }],
  };
}

function fixture(extra: Partial<LedgerFacts> = {}) {
  const ledger = { id: 'L1', name: '大阪出差', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, startsOn: null, endsOn: null, timeZone: 'Asia/Tokyo' };
  const participants: Row[] = [{ id: 'P1', name: '喵', isGuest: 0 }, { id: 'P2', name: '小王', isGuest: 0 }];
  const facts: LedgerFacts = {
    ledger, participants, members: [{ actorId: 'A1', participantId: 'P1' }], exchangeRates: [], places: [], plans: [],
    expenses: [bill('E1', 'P2', '6400'), bill('E2', 'P1', '3600', 'card')],
    transfers: [{ id: 'T1', ledgerId: 'L1', fromParticipantId: 'P2', toParticipantId: 'P1', amountMinor: '500', currency: 'JPY', version: '1', deletedAt: null }],
    reimbursements: [{ id: 'R1', ledgerId: 'L1', expenseId: 'E2', participantId: 'P1', amountMinor: '1800', currency: 'JPY', deletedAt: null }],
    ...extra,
  };
  const reader: LedgerReader = {
    ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger,
    profile: async () => ({ displayName: '喵' }), conversation: async () => ({ id: 'C1', scope: 'ledger', ledgerId: 'L1' }),
    chatHistory: async () => { throw new Error('unused'); }, referenceMessages: async () => [], proposalCards: async () => [],
  };
  return { reader, env, conversationId: 'C1' };
}

const card = (changes: unknown[]) => validateTool('propose_expense_changes', { changes }, fixture());
const ok = { kind: 'expenseChanges', targetLedgerId: null };

test('every kind of change on a current version becomes one pending card', async () => {
  assert.deepEqual(await card([
    { op: 'reimburse', expense_id: 'E1', version: '2' },
    { op: 'reimburse', expense_id: 'E2', version: '2', amount: '1000' },
    { op: 'unreimburse', expense_id: 'E2', version: '2' },
    { op: 'update', expense_id: 'E1', version: '2', expense: { merchant: '一兰拉面', amount: '7000', currency: 'JPY', payer: '小王' } },
    { op: 'delete', expense_id: 'E1', version: '2' },
    { op: 'cashback', expense_id: 'E2', version: '2', amount: '15', currency: 'CNY' },
    { op: 'delete_transfer', transfer_id: 'T1', version: '1' },
  ]), ok);
});

test('a stale or unknown version asks the model to read the bill again', async () => {
  const stale = await card([{ op: 'delete', expense_id: 'E1', version: '1' }]);
  assert.ok('error' in stale && /changed/.test(stale.error));
  assert.ok('error' in await card([{ op: 'delete', expense_id: 'E9', version: '1' }]));
  assert.ok('error' in await card([{ op: 'delete_transfer', transfer_id: 'T9', version: '1' }]));
});

test('reimbursements stay on the current user\'s own share and never exceed it', async () => {
  const over = await card([{ op: 'reimburse', expense_id: 'E1', version: '2', amount: '3201' }]);
  assert.ok('error' in over);
  const noShare = fixture();
  (await noShare.reader.ledgerFacts('L1'))!.expenses[0].consumers = [{ lineId: 'E11', participantId: 'P2', weight: '1' }];
  assert.ok('error' in await validateTool('propose_expense_changes', { changes: [{ op: 'reimburse', expense_id: 'E1', version: '2' }] }, noShare));
  assert.ok('error' in await card([{ op: 'unreimburse', expense_id: 'E1', version: '2' }]));
});

test('a reimbursement next to an update of the same bill is checked when the card is accepted', async () => {
  assert.deepEqual(await card([
    { op: 'update', expense_id: 'E1', version: '2', expense: { merchant: '一兰', amount: '6400', currency: 'JPY', payer: '小王', treat: { by: '小王' } } },
    { op: 'reimburse', expense_id: 'E1', version: '2', amount: '6400' },
  ]), ok);
});

test('cashback only goes on the current user\'s card payment', async () => {
  assert.ok('error' in await card([{ op: 'cashback', expense_id: 'E1', version: '2', amount: '15' }]));
  assert.ok('error' in await card([{ op: 'cashback', expense_id: 'E2', version: '2', amount: '0' }]));
});

test('an update is validated like a new bill and malformed entries are rejected', async () => {
  assert.ok('error' in await card([{ op: 'update', expense_id: 'E1', version: '2', expense: { merchant: '一兰', amount: 'abc', currency: 'JPY', payer: '小王' } }]));
  assert.ok('error' in await card([{ op: 'update', expense_id: 'E1', version: '2' }]));
  assert.ok('error' in await card([]));
  assert.ok('error' in await card([{ op: 'rename', expense_id: 'E1', version: '2' }]));
  assert.ok('error' in await card([{ op: 'delete', transfer_id: 'T1', version: '1' }]));
});

// The update's expense schema only names the propose_expense fields; the card checks them.
test('an update takes the propose_expense fields and refuses others', async () => {
  const update = (expense: unknown) => card([{ op: 'update', expense_id: 'E1', version: '2', expense }]);
  assert.deepEqual(await update({ merchant: '一兰拉面', amount: '7000', currency: 'JPY', payer: '小王', items: [{ name: '拉面', amount: '7000' }] }), ok);
  assert.match((await update({ merchant: '一兰拉面', amout: '7000', currency: 'JPY', payer: '小王' }) as { error: string }).error,
    /^expense takes the propose_expense fields: .*amout: not a field/);
});
