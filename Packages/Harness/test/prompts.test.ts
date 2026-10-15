import assert from 'node:assert/strict';
import { test } from 'node:test';

import { chatSystemPrompt } from '../src/scenes/index.ts';
import { userContext } from '../src/context/tags.ts';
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

test('the glossary follows the reply language and stays out of the system prompt', () => {
  assert.match(userContext({ locale: 'zh-Hans-CN', timeZone: 'Asia/Shanghai' }), /<glossary>\nyour name: 饭团\napp name: 喵旅\ntrip: 旅行 \(never 账本\)/);
  assert.match(userContext({ locale: 'zh-CN', timeZone: 'Asia/Shanghai' }), /your name: 饭团/);
  assert.doesNotMatch(userContext({ locale: 'zh-Hant-TW', timeZone: 'Asia/Taipei' }), /<glossary>/);
  assert.match(userContext({ locale: 'en-US', timeZone: 'America/New_York' }), /<glossary>\nyour name: Musubi\n/);
  assert.match(userContext({ locale: 'ja-JP', timeZone: 'Asia/Tokyo' }), /<glossary>\nyour name: むすび\n/);
  for (const scope of ['trip', 'ledger', 'home'] as const) assert.doesNotMatch(chatSystemPrompt(scope), /饭团|旅行|账本/);
});
