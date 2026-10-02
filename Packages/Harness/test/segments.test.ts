import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { test } from 'node:test';

import { SegmentBuffer, splitSegments } from '../src/agent/segments.ts';

const { cases } = JSON.parse(readFileSync(resolve(import.meta.dirname, '../contracts/segments.json'), 'utf8')) as
  { cases: { name: string; text: string; segments: string[] }[] };

for (const c of cases) {
  test(`splitSegments: ${c.name}`, () => {
    assert.deepEqual(splitSegments(c.text), c.segments);
  });
}

function stream(chunks: string[]) {
  const buffer = new SegmentBuffer();
  const emitted = chunks.flatMap(chunk => buffer.push(chunk));
  return { emitted, flushed: buffer.flush() };
}

for (const c of cases) {
  test(`SegmentBuffer one character at a time: ${c.name}`, () => {
    const { emitted, flushed } = stream([...c.text]);
    assert.deepEqual([...emitted, ...flushed], c.segments);
  });
}

test('SegmentBuffer holds back the sentence still being written', () => {
  const buffer = new SegmentBuffer();
  assert.deepEqual(buffer.push('在的。\n<ne'), []);
  assert.deepEqual(buffer.push('xt/>\n有什'), ['在的。']);
  assert.deepEqual(buffer.push('么事？'), []);
  assert.deepEqual(buffer.flush(), ['有什么事？']);
  assert.deepEqual(buffer.flush(), []);
});

test('SegmentBuffer holds a list until a non-list paragraph follows', () => {
  const buffer = new SegmentBuffer();
  assert.deepEqual(buffer.push('- 住宿\n\n-'), []);
  assert.deepEqual(buffer.push(' 餐饮\n\n合计'), ['- 住宿\n- 餐饮']);
  assert.deepEqual(buffer.flush(), ['合计']);
});

test('SegmentBuffer breaks between text blocks', () => {
  const buffer = new SegmentBuffer();
  assert.deepEqual(buffer.push('我先查一下。'), []);
  buffer.breakBlock();
  assert.deepEqual(buffer.push('查到了'), ['我先查一下。']);
  assert.deepEqual(buffer.flush(), ['查到了']);
});
