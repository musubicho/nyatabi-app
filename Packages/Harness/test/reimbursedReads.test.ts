import assert from 'node:assert/strict';
import { test } from 'node:test';
import { getExpense, queryExpenses } from '../src/tools/expenses.ts';
import { readResult } from '../src/tools/support/readResult.ts';
import { analysisContext, analysisFacts, expense } from './support/analysisFacts.ts';

function facts() {
  const base = analysisFacts();
  const dinner = expense('100', '10000');
  dinner.expense.version = '3';
  const taxi = expense('101', '3000', 'CNY', '2026-10-04 03:00:00.000');
  taxi.expense.version = '1';
  base.expenses = [dinner, taxi];
  base.reimbursements = [
    { id: '501', ledgerId: '1', expenseId: '100', participantId: '11', amountMinor: '3000', currency: 'CNY', deletedAt: null },
    { id: '502', ledgerId: '1', expenseId: '101', participantId: '11', amountMinor: '1500', currency: 'CNY', deletedAt: '2026-10-05 00:00:00.000' },
  ];
  return base;
}

test('list rows and details carry the version an edit card must quote', async () => {
  const context = analysisContext(facts());
  const list = await queryExpenses({ view: 'list' }, context);
  assert.deepEqual('expenses' in list && list.expenses.map(row => [row.id, row.version]), [['101', '1'], ['100', '3']]);
  const detail = await getExpense({ expense_id: '100' }, context);
  assert.equal(detail.expense.version, '3');
});

test('details show the reimbursed part of each share, clamped to the share', async () => {
  const data = facts();
  data.reimbursements![0].amountMinor = '9000';
  const detail = await getExpense({ expense_id: '100' }, analysisContext(data));
  const alice = detail.expense.shares.find(share => share.participant.id === '11');
  assert.deepEqual(alice?.reimbursed, { amount: '50.00', currency: 'CNY' });
  assert.equal(detail.expense.shares.find(share => share.participant.id === '12')?.reimbursed, undefined);
});

test('out_of_pocket subtracts live reimbursements from the borne share', async () => {
  const context = analysisContext(facts());
  const summary = await queryExpenses({ view: 'summary', measure: { kind: 'out_of_pocket', participant_id: '11' } }, context);
  assert.deepEqual('totals_by_currency' in summary && summary.totals_by_currency, [{ amount: '35.00', currency: 'CNY' }]);
  const borne = await queryExpenses({ view: 'summary', measure: { kind: 'borne', participant_id: '11' } }, context);
  assert.deepEqual('totals_by_currency' in borne && borne.totals_by_currency, [{ amount: '65.00', currency: 'CNY' }]);
});

test('unreimbursed_for keeps only bills where that member still bears an unreimbursed share', async () => {
  const context = analysisContext(facts());
  const list = await queryExpenses({ view: 'list', filter: { unreimbursed_for: '11' } }, context);
  assert.deepEqual('expenses' in list && list.expenses.map(row => row.id), ['101']);
  assert.ok('error' in await readResult(() => queryExpenses({ view: 'list', filter: { unreimbursed_for: '999' } }, context)));
});

test('a reimbursement change invalidates a list cursor', async () => {
  const data = facts();
  const context = analysisContext(data);
  const first = await queryExpenses({ view: 'list', limit: 1 }, context);
  data.reimbursements![0].amountMinor = '1000';
  const next = await readResult(() => queryExpenses({ view: 'list', limit: 1, cursor: 'next_cursor' in first ? first.next_cursor! : '' }, context));
  assert.ok('error' in next && JSON.parse(next.error).code === 'data_changed');
});
