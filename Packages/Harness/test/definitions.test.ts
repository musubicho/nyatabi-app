import assert from 'node:assert/strict';
import { test } from 'node:test';

import { COVERS, ledgerSchema } from '../src/tools/support/ledgerSchema.ts';

test('ledger cover enum matches the covers the validator keeps', () => {
  assert.deepEqual((ledgerSchema.properties as Record<string, any>).cover.enum, COVERS);
});

