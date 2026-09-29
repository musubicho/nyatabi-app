import assert from 'node:assert/strict';
import { test } from 'node:test';

import { checkTools } from './parity/tools.ts';
import { fixture } from './fixtures.ts';

for (const locale of ['en-US', 'en-CN', 'en-JP']) {
  for (const file of ['tools-ledger', 'tools-home', 'ledger-conversation', 'home-conversation']) {
    test(`tool validation matches Swift (${locale} ${file})`, async () => {
      assert.deepEqual(await checkTools(fixture(locale, file)), []);
    });
  }
}
