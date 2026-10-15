import { calculate } from '../../src/tools/calculate.ts';
import { getExpense, queryExpenses } from '../../src/tools/expenses.ts';
import { readResult } from '../../src/tools/support/readResult.ts';
import { analysisContext, analysisFacts, expense } from '../support/analysisFacts.ts';
import { Mismatch } from './support.ts';

/** Independent behavioral cases run unchanged in Node and bare JavaScriptCore. */
export async function checkAnalysis(): Promise<string[]> {
  const m = new Mismatch();
  for (const [expression, places, expected, fraction] of [
    ['0.1+0.2', 2, '0.30', ['3', '10']],
    ['(10000-6328.50)/3', 2, '1223.83', ['7343', '6']],
    ['1/3 + 1/6', 2, '0.50', ['1', '2']],
    ['-(-2+3)*4/2', 0, '-2', ['-2', '1']],
    ['2.675', 2, '2.68', ['107', '40']],
    ['-2.675', 2, '-2.68', ['-107', '40']],
    ['9007199254740993+1', 0, '9007199254740994', ['9007199254740994', '1']],
    ['100*(1+10/100)', 2, '110.00', ['110', '1']],
  ] as const) {
    const result = calculate({ expression, decimal_places: places });
    m.equal(expression, [result.value, result.exact_fraction.numerator, result.exact_fraction.denominator], [expected, ...fraction]);
  }
  for (const expression of ['2(3+4)', '10%', '\\frac{1}{2}', '1 +', '1+2garbage', 'Math.random()', '1e2', '2**3', '']) {
    const outcome = await readResult(() => calculate({ expression }));
    m.equal(`invalid expression ${expression}`, 'error' in outcome, true);
  }
  const facts = analysisFacts(), context = analysisContext(facts);
  const summary = await queryExpenses({ view: 'summary' }, context);
  m.equal('whole ledger currencies without repayments or deleted expenses', 'totals_by_currency' in summary && summary.totals_by_currency, [
    { amount: '101.01', currency: 'CNY' }, { amount: '300', currency: 'JPY' },
  ]);
  m.equal('expense count, not joined-row count', summary.matched_count, 3);
  for (const [measure, expected] of [
    [{ kind: 'expense_total' }, '100.00'], [{ kind: 'paid', participant_id: '11' }, '30.00'], [{ kind: 'borne', participant_id: '11' }, '0.00'],
  ] as const) {
    const result = await queryExpenses({ view: 'summary', filter: { from_date: '2026-10-04', category_ids: ['food'], payer_ids: ['11'] }, measure }, context);
    m.equal(`filter does not replace ${measure.kind}`, 'totals_by_currency' in result && result.totals_by_currency, [{ amount: expected, currency: 'CNY' }]);
    m.equal('treated member still matched', result.matched_count, 1);
  }
  const detail = await getExpense({ expense_id: '100', expected_snapshot: summary.snapshot }, context);
  m.equal('treat and paid shares differ', detail.expense.shares.map(s => [s.participant.id, s.money.amount]), [['11', '0.00'], ['12', '100.00']]);
  m.equal('tax and discount allocated by business rules', detail.expense.lines.map(l => l.shares.map(s => [s.participant.id, s.money.amount])), [
    [['11', '0.00'], ['12', '100.00']], [['11', '0.00'], ['12', '10.00']], [['11', '0.00'], ['12', '-10.00']],
  ]);
  const uneven = await getExpense({ expense_id: '101' }, context);
  m.equal('one-cent remainder follows business rules', uneven.expense.shares.map(s => s.money.amount), ['0.51', '0.50']);
  const first = await queryExpenses({ view: 'list', limit: 1 }, context);
  if (!('expenses' in first)) throw new Error('Expected a list');
  m.equal('first page', first.expenses.map(e => e.id), ['101']);
  const second = await queryExpenses({ view: 'list', limit: 2, cursor: first.next_cursor }, context);
  m.equal('next page', 'expenses' in second && second.expenses.map(e => e.id), ['100', '102']);
  const shuffled = JSON.parse(JSON.stringify(facts));
  shuffled.expenses.reverse(); shuffled.participants.reverse();
  for (const row of shuffled.expenses) { row.lines.reverse(); row.consumers.reverse(); row.payments.reverse(); }
  const reordered = await queryExpenses({ view: 'summary' }, analysisContext(shuffled));
  m.equal('same snapshot across storage order', reordered.snapshot, summary.snapshot);
  const reorderedDetail = await getExpense({ expense_id: '100' }, analysisContext(shuffled));
  m.equal('same detail across storage order', reorderedDetail, detail);
  facts.expenses.push(expense('104', '100'));
  const stale = await readResult(() => queryExpenses({ view: 'list', cursor: first.next_cursor }, context));
  m.equal('changed data invalidates pages', 'error' in stale && JSON.parse(stale.error).code, 'data_changed');
  const missing = await readResult(() => getExpense({ expense_id: '999' }, context));
  m.equal('missing detail', 'error' in missing && JSON.parse(missing.error).code, 'expense_not_found');
  const many = analysisFacts();
  many.expenses = Array.from({ length: 31 }, (_, i) => expense(String(1000 + i), '101'));
  const all = await queryExpenses({ view: 'summary' }, analysisContext(many));
  m.equal('more than 20 bills fully aggregated', 'totals_by_currency' in all && all.totals_by_currency, [{ amount: '31.31', currency: 'CNY' }]);
  return m.failures;
}
