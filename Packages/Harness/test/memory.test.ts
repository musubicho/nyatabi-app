import assert from 'node:assert/strict';
import { test } from 'node:test';

import { parseCandidates } from '../src/memory.ts';
import { checkMemory } from './parity/memory.ts';
import { fixture } from './fixtures.ts';

for (const locale of ['en-US', 'en-CN', 'en-JP']) {
  test(`memory extractor input matches Swift (${locale})`, () => {
    assert.deepEqual(checkMemory(fixture(locale, 'ledger-conversation')), []);
  });
}

const job = { runId: '1', text: '以后聚餐默认 AA/均摊', ledgerId: '2' };

test('parseCandidates accepts verbatim evidence', () => {
  const output = '{"memories":[{"key":"dining.split","text":"聚餐默认均摊","evidence":"聚餐默认 AA","operation":"remember"}]}';
  assert.deepEqual(parseCandidates(output, job), [{ key: 'dining.split', text: '聚餐默认均摊', evidence: '聚餐默认 AA', operation: 'remember' }]);
});

test('parseCandidates rejects evidence the user never wrote', () => {
  assert.throws(() => parseCandidates('{"memories":[{"key":"a","text":"x","evidence":"不存在","operation":"remember"}]}', job));
});

test('parseCandidates rejects bad keys, duplicates, missing operation and more than five', () => {
  const one = (key: string) => `{"key":"${key}","text":"x","evidence":"聚餐","operation":"remember"}`;
  assert.throws(() => parseCandidates(`{"memories":[${one('Bad')}]}`, job));
  assert.throws(() => parseCandidates(`{"memories":[${one('a')},${one('a')}]}`, job));
  assert.throws(() => parseCandidates('{"memories":[{"key":"a","text":"x","evidence":"聚餐"}]}', job));
  assert.throws(() => parseCandidates(`{"memories":[${['a', 'b', 'c', 'd', 'e', 'f'].map(one).join(',')}]}`, job));
});

test('parseCandidates allows an empty forget text', () => {
  const output = '{"memories":[{"key":"dining.split","text":"","evidence":"均摊","operation":"forget"}]}';
  assert.equal(parseCandidates(output, job)[0].operation, 'forget');
});
