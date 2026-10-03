import assert from 'node:assert/strict';
import test from 'node:test';
import { withCatalogPrice } from '../src/pricing.ts';

const zero = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 };
const model = (provider: string, id: string, api = 'anthropic-messages', cost = zero) => ({ provider, id, api, cost });

test('zero-priced Local AI model takes the catalog price on provider and id', () => {
  const priced = withCatalogPrice(model('anthropic', 'claude-sonnet-4-5'));
  assert.ok(priced.cost.input > 0 && priced.cost.output > 0);
  assert.ok(withCatalogPrice(model('openai', 'gpt-4o', 'openai-completions')).cost.input > 0);
});

test('unknown model keeps zeros', () => {
  assert.deepEqual(withCatalogPrice(model('openai', 'no-such-model', 'openai-completions')).cost, zero);
  assert.deepEqual(withCatalogPrice(model('custom', 'gpt-4o', 'openai-completions')).cost, zero);
});

test('an explicit price is kept', () => {
  const cost = { ...zero, input: 1 };
  assert.deepEqual(withCatalogPrice(model('anthropic', 'claude-sonnet-4-5', 'anthropic-messages', cost)).cost, cost);
});

test('lobehub models are never priced from the catalog', () => {
  assert.deepEqual(withCatalogPrice(model('anthropic', 'claude-sonnet-4-5', 'lobehub-webapi')).cost, zero);
});
