import assert from 'node:assert/strict';
import { test } from 'node:test';

import { checkPrompts } from './parity/prompts.ts';
import { fixture, nodeLocales } from './fixtures.ts';

for (const locale of nodeLocales) {
  test(`prompts and configuration match Swift (${locale})`, () => {
    assert.deepEqual(checkPrompts(fixture(locale, 'prompts')), []);
  });
}
