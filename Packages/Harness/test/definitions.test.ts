import assert from 'node:assert/strict';
import { test } from 'node:test';

import { homeExpenseSchema, ledgerSchema } from '../src/tools/definitions.ts';
import { COVERS } from '../src/tools/validate.ts';

test('ledger cover enum matches the covers the validator keeps', () => {
  assert.deepEqual((ledgerSchema.properties as Record<string, any>).cover.enum, COVERS);
});

test('home expense schema requires a ledger and stays closed', () => {
  assert.ok(homeExpenseSchema.required.includes('ledger') && homeExpenseSchema.required.includes('merchant'));
  assert.ok('ledger' in homeExpenseSchema.properties && 'merchant' in homeExpenseSchema.properties);
  assert.equal(homeExpenseSchema.additionalProperties, false);
});
