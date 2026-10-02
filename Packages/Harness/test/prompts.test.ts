import assert from 'node:assert/strict';
import { test } from 'node:test';

import { chatSystemPrompt } from '../src/prompts/chat.ts';
import { checkPrompts } from './parity/prompts.ts';
import { fixture, nodeLocales } from './fixtures.ts';

for (const locale of nodeLocales) {
  test(`prompts and configuration match Swift (${locale})`, () => {
    assert.deepEqual(checkPrompts(fixture(locale, 'prompts')), []);
  });
}

test('chat prompts ask for texting-style replies split by <next/>', () => {
  for (const scope of ['trip', 'ledger', 'home'] as const) {
    const prompt = chatSystemPrompt(scope);
    assert.match(prompt, /<reply_style>[\s\S]*<next\/>[\s\S]*<\/reply_style>/);
    assert.doesNotMatch(prompt, /Keep replies short and friendly/);
  }
});
