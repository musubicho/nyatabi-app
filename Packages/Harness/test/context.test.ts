import assert from 'node:assert/strict';
import { test } from 'node:test';

import { checkContextText } from './parity/context.ts';
import { fixture, nodeLocales } from './fixtures.ts';

const files = ['ledger-conversation', 'home-conversation', 'home-empty', 'compaction'];

for (const locale of nodeLocales) {
  for (const file of files) {
    test(`context text matches Swift (${locale} ${file})`, async () => {
      assert.deepEqual(await checkContextText(fixture(locale, file)), []);
    });
  }
}
