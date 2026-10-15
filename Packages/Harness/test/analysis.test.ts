import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { test } from 'node:test';
import { calculate } from '../src/tools/calculate.ts';
import { getExpense, queryExpenses } from '../src/tools/expenses.ts';
import { readResult, resultText, utf8 } from '../src/tools/support/readResult.ts';
import { checkAnalysis } from './parity/analysis.ts';
import { analysisContext, analysisFacts, expense } from './support/analysisFacts.ts';

test('ledger analysis and exact arithmetic behavioral contract', async () => assert.deepEqual(await checkAnalysis(), []));

test('arithmetic limits and final-only rounding', async () => {
  assert.equal(calculate({ expression: '(1/3)*3', decimal_places: 2 }).rounded, false);
  assert.equal(calculate({ expression: '-0.001', decimal_places: 2 }).value, '0.00');
  for (const [expression, code] of [
    ['1/(2-2)', 'division_by_zero'], ['1'.repeat(101), 'calculation_limit_exceeded'],
    ['('.repeat(34) + '1' + ')'.repeat(34), 'calculation_limit_exceeded'],
    [Array(130).fill('1').join('+'), 'calculation_limit_exceeded'],
    [Array(24).fill('9'.repeat(100)).join('*'), 'calculation_limit_exceeded'],
    ['1'.repeat(2049), 'calculation_limit_exceeded'],
  ]) {
    const outcome = await readResult(() => calculate({ expression }));
    assert.ok('error' in outcome);
    assert.equal(JSON.parse(outcome.error).code, code);
  }
  for (const decimal_places of [-1, 13, 0.5, '2', null]) {
    assert.ok('error' in await readResult(() => calculate({ expression: '1', decimal_places })));
  }
  assert.ok('error' in await readResult(() => calculate({ expression: '1', variable: 2 })));
});

test('filters, date boundaries, empty results and input validation', async () => {
  const facts = analysisFacts(), context = analysisContext(facts);
  facts.expenses[0].expense.merchant = 'CAFÉ, "Tokyo"\nDinner';
  const result = await queryExpenses({ view: 'summary', filter: { merchant: ' cafe\u0301 ' }, group_by: 'category' }, context);
  assert.equal(result.matched_count, 1);
  const days = await queryExpenses({ view: 'summary', group_by: 'day' }, context);
  assert.deepEqual('groups' in days && days.groups?.map(g => [g.key, g.matched_count]), [['2026-10-03', 1], ['2026-10-04', 2]]);
  const empty = await queryExpenses({ view: 'summary', filter: { from_date: '2026-10-05' } }, context);
  assert.equal(empty.matched_count, 0);
  assert.deepEqual('totals_by_currency' in empty && empty.totals_by_currency, []);
  for (const args of [
    { view: 'summary', filter: { from_date: '2026-02-30' } },
    { view: 'summary', filter: { from_date: '2026-10-04', before_date: '2026-10-04' } },
    { view: 'summary', filter: { category_ids: [] } },
    { view: 'summary', filter: { category_ids: ['food'], uncategorized: true } },
    { view: 'summary', filter: { payer_ids: ['999'] } },
    { view: 'summary', measure: { kind: 'paid' } },
    { view: 'summary', measure: { kind: 'expense_total', participant_id: '11' } },
    { view: 'summary', limit: 20 }, { view: 'list', group_by: 'day' }, { view: 'list', limit: 0 },
    { view: 'list', ledger_id: 'other' }, { view: 'list', cursor: 'broken' },
  ]) assert.ok('error' in await readResult(() => queryExpenses(args, context)), JSON.stringify(args));
});

test('day filtering uses ledger time zone through a DST boundary', async () => {
  const facts = analysisFacts();
  facts.ledger.timeZone = 'America/New_York';
  facts.expenses = [expense('100', '1', 'CNY', '2026-11-01 03:59:59.000'), expense('101', '1', 'CNY', '2026-11-01 04:00:00.000'),
    expense('102', '1', 'CNY', '2026-11-02 04:59:59.000'), expense('103', '1', 'CNY', '2026-11-02 05:00:00.000')];
  const result = await queryExpenses({ view: 'list', filter: { from_date: '2026-11-01', before_date: '2026-11-02' } }, analysisContext(facts));
  assert.deepEqual('expenses' in result && result.expenses.map(e => e.id), ['102', '101']);
});

test('scope, cursor and error boundaries do not expose other ledgers or hide host failures', async () => {
  const context = analysisContext();
  let reads = 0;
  const original = context.reader.ledgerFacts;
  context.reader.ledgerFacts = async id => { reads++; return original(id); };
  const first = await queryExpenses({ view: 'list', limit: 1 }, context);
  assert.equal(reads, 1);
  assert.ok('next_cursor' in first);
  const changedFilter = await readResult(() => queryExpenses({ view: 'list', filter: { merchant: 'Dinner' }, cursor: first.next_cursor }, context));
  assert.ok('error' in changedFilter);
  assert.equal(JSON.parse(changedFilter.error).code, 'invalid_cursor');
  const scopeError = await readResult(() => queryExpenses({ view: 'summary' }, { ...context, ledgerId: '9' }));
  assert.ok('error' in scopeError);
  assert.equal(reads, 2); // changed-filter read; scope check did not read another ledger
  context.reader.ledgerFacts = async () => { throw new Error('dataNotReady'); };
  await assert.rejects(readResult(() => queryExpenses({ view: 'summary' }, context)), /dataNotReady/);
});

test('snapshot changes on detail edits; removed references retain financial amounts', async () => {
  const facts = analysisFacts(), context = analysisContext(facts);
  const first = await getExpense({ expense_id: '100' }, context);
  facts.expenses[0].lines[0].name = 'Edited dinner';
  const stale = await readResult(() => getExpense({ expense_id: '100', expected_snapshot: first.snapshot }, context));
  assert.ok('error' in stale);
  assert.equal(JSON.parse(stale.error).code, 'data_changed');
  facts.participants = [];
  const detail = await getExpense({ expense_id: '100' }, context);
  assert.deepEqual(detail.expense.payments.map(p => [p.participant.name, p.money.amount]), [[null, '30.00'], [null, '70.00']]);
});

test('bounded outputs never claim truncated groups or partial details', async () => {
  const facts = analysisFacts(), context = analysisContext(facts);
  facts.expenses = [expense('100'), expense('101'), expense('102')];
  for (const row of facts.expenses) row.expense.merchant = '旅'.repeat(10000);
  const first = await queryExpenses({ view: 'list', limit: 3 }, context);
  assert.ok('expenses' in first);
  assert.equal(first.expenses.length, 2);
  assert.ok(first.next_cursor);
  assert.ok(utf8(resultText(first)).length <= 64 * 1024);
  const next = await queryExpenses({ view: 'list', cursor: first.next_cursor }, context);
  assert.ok('expenses' in next);
  assert.equal(next.expenses.length, 1);
  facts.expenses[0].expense.note = 'x'.repeat(66000);
  assert.ok('error' in await readResult(() => getExpense({ expense_id: '100' }, context)));
  facts.expenses = Array.from({ length: 101 }, (_, i) => expense(String(1000 + i), '1', 'JPY', new Date(Date.UTC(2026, 0, i + 1)).toISOString().replace('T', ' ').replace('Z', '')));
  const grouped = await readResult(() => queryExpenses({ view: 'summary', group_by: 'day' }, context));
  assert.ok('error' in grouped);
  assert.equal(JSON.parse(grouped.error).code, 'result_too_large');
});

test('numeric IDs order correctly and queries can be cancelled', async () => {
  const facts = analysisFacts();
  facts.expenses = [expense('9'), expense('10')];
  const context = analysisContext(facts);
  const result = await queryExpenses({ view: 'list' }, context);
  assert.deepEqual('expenses' in result && result.expenses.map(e => e.id), ['10', '9']);
  const controller = new AbortController();
  setTimeout(() => controller.abort(), 0);
  await assert.rejects(queryExpenses({ view: 'summary' }, { ...context, signal: controller.signal }), /Aborted/);
});

test('portable UTF-8 agrees with the host encoder', () => {
  for (const input of ['ASCII', '中文 😀 café', '\ud800', JSON.stringify({ text: '\ud800' })]) assert.deepEqual(utf8(input), new TextEncoder().encode(input));
});


test('native and portable hashing produce identical snapshots across batches and Unicode', async () => {
  const facts = analysisFacts();
  facts.expenses = Array.from({ length: 270 }, (_, i) => expense(String(1000 + i), '101'));
  facts.expenses[128].expense.merchant = 'Café 東京 \uD83D\uDE80';
  const context = analysisContext(facts);
  const portable = await queryExpenses({ view: 'list', limit: 1 }, context);
  const native = await queryExpenses({ view: 'list', limit: 1 }, { ...context, sha256: text => createHash('sha256').update(text, 'utf8').digest('hex') });
  assert.deepEqual(native, portable);
  if (!('next_cursor' in native)) throw new Error('Expected list');
  const next = await queryExpenses({ view: 'list', cursor: native.next_cursor }, context);
  assert.equal(next.snapshot, native.snapshot);
});
