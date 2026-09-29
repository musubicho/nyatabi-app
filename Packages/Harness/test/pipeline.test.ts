import assert from 'node:assert/strict';
import { test } from 'node:test';

import { checkPipeline } from './parity/pipeline.ts';
import { fixture, nodeLocales } from './fixtures.ts';

for (const locale of nodeLocales) {
  for (const file of ['ledger-conversation', 'home-conversation', 'home-empty', 'compaction']) {
    test(`prepareContext matches Swift (${locale} ${file})`, async () => {
      assert.deepEqual(await checkPipeline(fixture(locale, file)), []);
    });
  }
}
