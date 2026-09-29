import assert from 'node:assert/strict';
import { test } from 'node:test';

import { checkDates } from './parity/dates.ts';
import { fixture } from './fixtures.ts';

for (const locale of ['en-US', 'en-CN', 'en-JP']) {
  test(`date parsing matches Swift (${locale})`, () => {
    assert.deepEqual(checkDates(fixture(locale, 'prompts')), []);
  });
}
