import assert from 'node:assert/strict';
import test from 'node:test';
import { parseStreamingJson } from '@earendil-works/pi-ai/utils/json-parse';
import { draftArguments, sceneDraft } from '../src/agent/draft.ts';
import { queryExpensesTool } from '../src/tools/expenses.ts';
import { proposeExpenseTool } from '../src/tools/proposeExpense.ts';
import { proposePlansTool } from '../src/tools/proposePlans.ts';
import { plansSchema } from '../src/tools/proposePlans.ts';
import { expenseSchema } from '../src/tools/proposeExpense.ts';
import { proposeLedgerSchema } from '../src/scenes/home/tools/proposeLedger.ts';

const draft = (schema: object, json: string) => draftArguments(schema, parseStreamingJson(json));

test('truncated array items and enums are dropped until they are valid', () => {
  assert.deepEqual(draft(plansSchema, '{"plans":[{"kind":"sight","title":"Shuri"},{"kind":"sig'), {
    plans: [{ kind: 'sight', title: 'Shuri' }],
  });
  assert.deepEqual(draft(plansSchema, '{"plans":[{"kind":"sight","title":"Shuri"},{"kind":"sight","title":"Ka'), {
    plans: [{ kind: 'sight', title: 'Shuri' }, { kind: 'sight', title: 'Ka' }],
  });
  assert.equal(draft(plansSchema, '{"plans":[{"kind":"sig'), null);
});

test('missing required fields make the object invalid', () => {
  assert.equal(draft(expenseSchema, '{"merchant":"Lawson","amount":"12'), null);
  assert.equal(draft(plansSchema, '{"pla'), null);
  assert.deepEqual(draft(expenseSchema, '{"merchant":"Lawson","amount":"12","currency":"JPY","payer":"Me'), {
    merchant: 'Lawson', amount: '12', currency: 'JPY', payer: 'Me',
  });
});

test('invalid optional fields are dropped', () => {
  assert.deepEqual(draft(expenseSchema, '{"merchant":"A","amount":"1","currency":"JPY","payer":"B","category":"fo'), {
    merchant: 'A', amount: '1', currency: 'JPY', payer: 'B',
  });
  assert.deepEqual(draft(expenseSchema, '{"merchant":"A","amount":"1","currency":"JPY","payer":"B","items":[{"name":"Tea","quantity":"2"}],"place":{"area":"Naha"}}'), {
    merchant: 'A', amount: '1', currency: 'JPY', payer: 'B',
  });
});

test('arrays are cut at maxItems', () => {
  const plans = Array.from({ length: 10 }, (_, index) => ({ kind: 'meal', title: `Meal ${index}` }));
  assert.equal((draftArguments(plansSchema, { plans }) as { plans: unknown[] }).plans.length, 8);
});

test('only card tools stream drafts, and only once their first frame has what the card leads with', () => {
  const tools = [proposeExpenseTool, proposePlansTool, queryExpensesTool];
  assert.equal(sceneDraft(tools, 'propose_expense', parseStreamingJson('{"merchant":"Lawson","amount":"12')), null);
  assert.deepEqual(sceneDraft(tools, 'propose_expense', parseStreamingJson('{"merchant":"Lawson","amount":"12","currency":"JPY","payer":"Me"')), {
    name: 'propose_expense', arguments: { merchant: 'Lawson', amount: '12', currency: 'JPY', payer: 'Me' },
  });
  assert.equal(sceneDraft(tools, 'propose_plans', parseStreamingJson('{"plans":[')), null);
  assert.equal(sceneDraft(tools, 'query_expenses', { query: 'ramen' }), null);
  assert.equal(sceneDraft(tools, 'missing', {}), null);
});

test('half-written dates and times are held back', () => {
  assert.deepEqual(draft(plansSchema, '{"plans":[{"kind":"meal","title":"Soba","startDate":"2026-10-0'), {
    plans: [{ kind: 'meal', title: 'Soba' }],
  });
  assert.deepEqual(draft(plansSchema, '{"plans":[{"kind":"meal","title":"Soba","startDate":"2026-10-05","startTime":"12:'), {
    plans: [{ kind: 'meal', title: 'Soba', startDate: '2026-10-05' }],
  });
  assert.deepEqual(draft(expenseSchema, '{"merchant":"A","amount":"1","currency":"JPY","payer":"B","occurred_at":"2026-10-05T1'), {
    merchant: 'A', amount: '1', currency: 'JPY', payer: 'B',
  });
  assert.deepEqual(draft(proposeLedgerSchema, '{"name":"Okinawa","currency":"JPY","members":[],"startsOn":"2026-10-01","stays":[{"area":"Naha","checkIn":"2026-10-01","checkOut":"2026-1'), {
    name: 'Okinawa', currency: 'JPY', members: [], startsOn: '2026-10-01', stays: [],
  });
});
