import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { ExpenseRows, LedgerFacts, LedgerReader, Row } from '../src/ports.ts';
import { getExpenseTool } from '../src/tools/expenses.ts';
import { validateTool } from './support/validateTool.ts';

const env = { actorId: 'A1', now: Date.parse('2026-12-25T12:00:00+09:00'), locale: 'zh-CN', timeZone: 'Asia/Tokyo' };
const osaka = { id: 'L1', name: '大阪出差', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, startsOn: null, endsOn: null, timeZone: 'Asia/Tokyo' };
const ledger = (id: string, name: string) => ({ ...osaka, id, name });

const hotel: ExpenseRows = {
  expense: { id: '11', ledgerId: 'L1', merchant: '新阪急酒店', currency: 'JPY', category: 'lodging', occurredAt: '2026-12-24 06:00:00.000', timeZone: 'Asia/Tokyo', version: '3', deletedAt: null },
  lines: [
    { id: '111', expenseId: '11', kind: 'item', name: '房费', amountMinor: '30000', quantity: '1', sortOrder: '0', splitRule: 'weighted' },
    { id: '112', expenseId: '11', kind: 'item', name: '小王的票', amountMinor: '4000', quantity: '1', sortOrder: '1', splitRule: 'weighted' },
    { id: '113', expenseId: '11', kind: 'discount', name: 'Refund', amountMinor: '-1000', quantity: '1', sortOrder: '2', splitRule: 'proportional', refundedAt: '2026-12-25 01:00:00.000' },
  ],
  consumers: [
    { lineId: '111', participantId: 'P1', weight: '1' }, { lineId: '111', participantId: 'P2', weight: '1' },
    { lineId: '112', participantId: 'P2', weight: '1' },
  ],
  payments: [{ expenseId: '11', participantId: 'P1', amountMinor: '33000', method: null }],
};

function fixture(ledgers: Row[] = [osaka, ledger('L2', '东京周末'), ledger('L3', '冲绳')]) {
  const participants: Row[] = [{ id: 'P1', name: '喵', isGuest: 0 }, { id: 'P2', name: '小王', isGuest: 0 }];
  const facts: LedgerFacts = {
    ledger: osaka, participants, members: [{ actorId: 'A1', participantId: 'P1' }], exchangeRates: [], places: [], plans: [],
    expenses: [hotel], transfers: [], reimbursements: [],
  };
  const reader: LedgerReader = {
    ledgerFacts: async () => facts, activeLedgers: async () => ledgers, ledger: async () => osaka,
    profile: async () => ({ displayName: '喵' }), conversation: async () => ({ id: 'C1', scope: 'ledger', ledgerId: 'L1' }),
    chatHistory: async () => { throw new Error('unused'); }, referenceMessages: async () => [], proposalCards: async () => [],
  };
  return { reader, env, conversationId: 'C1' };
}

const card = (changes: unknown[], ledgers?: Row[]) => validateTool('propose_expense_changes', { changes }, fixture(ledgers));
const ok = { kind: 'expenseChanges', targetLedgerId: null };
const error = async (changes: unknown[], pattern: RegExp, ledgers?: Row[]) => {
  const result = await card(changes, ledgers);
  assert.ok('error' in result && pattern.test(result.error), JSON.stringify(result));
};

test('a merchant refund of the whole bill or one item becomes a card row', async () => {
  assert.deepEqual(await card([
    { op: 'refund', expense_id: '11', version: '3', amount: '2000', refunded_on: '2026-12-26' },
    { op: 'refund', expense_id: '11', version: '3', amount: '4000', item: '小王的票' },
  ]), ok);
});

test('a refund cannot exceed the bill or the item, and the item must be one of its lines', async () => {
  await error([{ op: 'refund', expense_id: '11', version: '3', amount: '33001' }], /more than/);
  await error([{ op: 'refund', expense_id: '11', version: '3', amount: '33000' }], /whole bill.*delete/);
  await error([{ op: 'refund', expense_id: '11', version: '3', amount: '4001', item: '小王的票' }], /more than/);
  await error([{ op: 'refund', expense_id: '11', version: '3', amount: '100', item: '早餐' }], /房费.*小王的票/);
  await error([{ op: 'refund', expense_id: '11', version: '3', amount: '100', refunded_on: '12/26' }], /yyyy-MM-dd/);
  await error([{ op: 'refund', expense_id: '11', version: '3' }], /./);
});

test('a move names another active ledger; otherwise the model gets the names to ask with', async () => {
  assert.deepEqual(await card([{ op: 'move', expense_id: '11', version: '3', ledger: '东京周末' }]), ok);
  await error([{ op: 'move', expense_id: '11', version: '3', ledger: '东京' }], /东京周末.*冲绳/);
  await error([{ op: 'move', expense_id: '11', version: '3', ledger: '大阪出差' }], /already/);
  await error([{ op: 'move', expense_id: '11', version: '3', ledger: '东京周末' }], /more than one/, [osaka, ledger('L2', '东京周末'), ledger('L4', '东京周末')]);
  await error([{ op: 'move', expense_id: '11', version: '3' }], /./);
});

test('get_expense marks a refund line with its local date', async () => {
  const outcome = await getExpenseTool.run!({ expense_id: '11' }, { ...fixture(), scope: 'ledger', ledgerId: 'L1' } as never) as { text: string };
  assert.ok(outcome.text, JSON.stringify(outcome));
  const result = JSON.parse(outcome.text) as { expense: { lines: { name: string; refunded_on?: string | null }[] } };
  assert.equal(result.expense.lines.find(line => line.name === 'Refund')?.refunded_on, '2026-12-25');
  assert.equal(result.expense.lines.find(line => line.name === '房费')?.refunded_on, undefined);
});
