import assert from 'node:assert/strict';
import { test } from 'node:test';

import { ledgerSchema } from '../src/tools/definitions/index.ts';
import { COVERS } from '../src/scenes/home/tools/proposeLedger.ts';

test('ledger cover enum matches the covers the validator keeps', () => {
  assert.deepEqual((ledgerSchema.properties as Record<string, any>).cover.enum, COVERS);
});

