import assert from 'node:assert/strict';
import { test } from 'node:test';

import { advanceIds, newEntityId } from '../src/ids.ts';

test('entity ids encode milliseconds since the Musubicho epoch above 22 random bits', () => {
  const id = BigInt(newEntityId(1_790_553_600_000 + 5, 7));
  assert.equal(id >> 22n, 5n);
});

test('entity ids stay strictly increasing, including past an advanced id', () => {
  advanceIds('99999999999999999');
  const a = BigInt(newEntityId(1_790_553_600_001, 0));
  const b = BigInt(newEntityId(1_790_553_600_001, 0));
  assert.ok(a > 99999999999999999n && b > a);
});

test('entity ids accept fractional milliseconds like Swift Date values', () => {
  assert.equal(BigInt(newEntityId(1_790_553_600_005.75, 0)) >> 22n >= 5n, true);
});
