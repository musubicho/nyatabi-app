import assert from 'node:assert/strict';
import { test } from 'node:test';

import { compareKeys, foundationJSON, graphemeCount, trimSwift } from '../src/foundation.ts';

test('foundationJSON escapes like JSONSerialization', () => {
  assert.equal(foundationJSON({ 'a/b': 'x/y\n\t\r\b\f\u0001\u001f"\\ \u007fé😀' }), '{"a\\/b":"x\\/y\\n\\t\\r\\b\\f\\u0001\\u001f\\"\\\\ \u007fé😀"}');
});

test('foundationJSON prints integers, booleans, null and nested arrays', () => {
  assert.equal(foundationJSON([42, true, null, [1, { b: 1, a: 2 }]]), '[42,true,null,[1,{"a":2,"b":1}]]');
});

test('foundationJSON keeps insertion order when not sorting', () => {
  assert.equal(foundationJSON({ b: 1, a: 2 }, { sortedKeys: false }), '{"b":1,"a":2}');
});

test('compareKeys follows Foundation sortedKeys collation', () => {
  const keys = ['b', 'a', 'B', 'é', 'Z', '_', '10', '9', '中'];
  assert.deepEqual([...keys].sort(compareKeys), ['_', '9', '10', 'a', 'b', 'B', 'é', 'Z', '中']);
  assert.deepEqual(['minItems', 'minimum', 'endsOn', 'ends_at'].sort(compareKeys), ['ends_at', 'endsOn', 'minimum', 'minItems']);
});

test('trimSwift distinguishes whitespaces from whitespacesAndNewlines', () => {
  assert.equal(trimSwift('　 a\n', 'whitespaces'), 'a\n');
  assert.equal(trimSwift('　 a\n ', 'whitespacesAndNewlines'), 'a');
});

test('graphemeCount counts extended grapheme clusters', () => {
  assert.equal(graphemeCount('👨‍👩‍👧é'), 2);
});
