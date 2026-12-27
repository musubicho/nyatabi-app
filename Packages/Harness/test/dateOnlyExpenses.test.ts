import assert from 'node:assert/strict';
import { test } from 'node:test';

import { ledgerSections } from '../src/ledger/context.ts';
import { readExpensesTool } from '../src/modes/code/readExpenses.ts';
import { getExpenseTool, queryExpensesTool } from '../src/tools/expenses.ts';
import type { ToolContext } from '../src/tools/support/sceneTool.ts';
import { analysisContext, analysisFacts, expense } from './support/analysisFacts.ts';

// Imported from a file with only a date: stored at 00:00 in Asia/Tokyo on 10/5. The ledger and device zone differ (UTC).
function facts() {
  const base = analysisFacts();
  const imported = expense('104', '500', 'CNY', '2026-10-04 15:00:00.000');
  imported.expense.merchant = 'Imported';
  const timed = expense('105', '700', 'CNY', '2026-10-04 15:00:30.000');
  timed.expense.merchant = 'Timed';
  return { ...base, ledger: { ...base.ledger, timeZone: 'UTC' }, expenses: [...base.expenses, imported, timed] };
}

function context(): ToolContext {
  const { reader, env } = analysisContext(facts());
  return { reader, env, conversationId: '2', runId: 'R', ledgerId: '1', signal: new AbortController().signal, toolCallId: 'c', host: {}, turn: { nearbySearched: false } };
}

async function run(tool: typeof getExpenseTool, args: unknown) {
  const outcome = await tool.run!(args, context());
  assert.ok('text' in outcome, JSON.stringify(outcome));
  return JSON.parse(outcome.text);
}

test('recent expenses give a date-only expense its date in its own zone, without a time', async () => {
  const { reader, env } = analysisContext(facts());
  const text = (await ledgerSections(reader, env, '1', '2')).expenses ?? '';
  assert.match(text, /expense 104: 10\/5 Imported /);
  assert.match(text, /expense 105: 10\/5 00:00 Timed /);
});

test('expense reads give a date-only expense as YYYY-MM-DD in its own zone', async () => {
  const list = await run(queryExpensesTool, { view: 'list', limit: 20 });
  const listed = Object.fromEntries(list.expenses.map((e: { id: string }) => [e.id, e]));
  assert.equal(listed['104'].occurred_at, '2026-10-05');
  assert.equal(listed['104'].local_date, '2026-10-05');
  assert.equal(listed['105'].occurred_at, '2026-10-04T15:00:30Z');
  const onDay = await run(queryExpensesTool, { view: 'list', limit: 20, filter: { from_date: '2026-10-05', before_date: '2026-10-06' } });
  assert.deepEqual(onDay.expenses.map((e: { id: string }) => e.id), ['104']);

  assert.equal((await run(getExpenseTool, { expense_id: '104' })).expense.occurred_at, '2026-10-05');
  assert.equal((await run(getExpenseTool, { expense_id: '105' })).expense.occurred_at, '2026-10-04T15:00:30Z');

  const all = await run(readExpensesTool, {});
  const read = all.expenses.find((e: { id: string }) => e.id === '104');
  assert.equal(read.occurred_at, '2026-10-05');
  assert.equal(read.local_date, '2026-10-05');
  const order = all.expenses.map((e: { id: string }) => e.id);
  assert.ok(order.indexOf('104') < order.indexOf('105'), order.join(','));
});
