import assert from 'node:assert/strict';
import { test } from 'node:test';

import { getExpenseTool } from '../src/tools/expenses.ts';
import { RETURNS } from '../src/modes/code/returns.ts';
import { readExpensesTool } from '../src/modes/code/readExpenses.ts';
import type { ToolContext } from '../src/tools/support/sceneTool.ts';
import { analysisContext } from './support/analysisFacts.ts';
import { schemaProblems } from './support/schemaCheck.ts';

function context(): ToolContext {
  const { reader, env } = analysisContext();
  return { reader, env, conversationId: '2', runId: 'R', ledgerId: '1', signal: new AbortController().signal, toolCallId: 'c', host: {}, turn: { nearbySearched: false } };
}

async function read(args?: unknown) {
  const outcome = await readExpensesTool.run!(args, context());
  assert.ok('text' in outcome, JSON.stringify(outcome));
  return JSON.parse(outcome.text) as { time_zone: string; expenses: { id: string; local_date: string; occurred_at: string }[] };
}

test('read_expenses returns every expense oldest first, each with the same detail get_expense gives', async () => {
  const all = await read();
  assert.deepEqual(schemaProblems(all, RETURNS.read_expenses as never), []);
  assert.ok(all.expenses.length >= 3);
  assert.deepEqual(all.expenses.map(e => e.occurred_at), [...all.expenses.map(e => e.occurred_at)].sort());
  for (const expense of all.expenses) {
    const detail = await getExpenseTool.run!({ expense_id: expense.id }, context());
    assert.ok('text' in detail);
    const { local_date: _, ...rest } = expense;
    assert.deepEqual(rest, JSON.parse(detail.text).expense, expense.id);
  }
});

test('a ledger too large for one read says to read it in date ranges', async () => {
  const { reader, env } = analysisContext();
  const facts = (await reader.ledgerFacts('1'))!;
  const template = facts.expenses[0];
  facts.expenses = Array.from({ length: 3000 }, (_, i) => ({ ...template, expense: { ...template.expense, id: String(1000 + i), merchant: 'x'.repeat(1500) } }));
  const big = { ...reader, ledgerFacts: async () => facts };
  const outcome = await readExpensesTool.run!({}, { ...context(), reader: big, env });
  assert.ok('error' in outcome);
  assert.match(outcome.error, /from_date and before_date/);
});

test('read_expenses keeps only the dates asked for, and rejects bad dates', async () => {
  const all = await read();
  const first = all.expenses[0].local_date;
  const later = await read({ from_date: first });
  assert.equal(later.expenses.length, all.expenses.length);
  const none = await read({ before_date: first });
  assert.equal(none.expenses.length, 0);
  const only = await read({ from_date: first, before_date: '9999-12-31' });
  assert.ok(only.expenses.every(e => e.local_date >= first));
  const bad = await readExpensesTool.run!({ from_date: '10/04' }, context());
  assert.ok('error' in bad && /YYYY-MM-DD/.test(bad.error));
  const flipped = await readExpensesTool.run!({ from_date: '2026-10-05', before_date: '2026-10-04' }, context());
  assert.ok('error' in flipped);
});