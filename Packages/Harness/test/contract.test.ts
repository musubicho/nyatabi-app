import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { test } from 'node:test';

import { StoreError } from '../src/errors.ts';
import { MemoryStore } from './support/memoryStore.ts';

const { scenarios } = JSON.parse(readFileSync(resolve(import.meta.dirname, '../contracts/store.json'), 'utf8'));

function substitute(value: unknown, aliases: Map<string, string>): unknown {
  if (typeof value === 'string') return value.replace(/\$([A-Z][A-Z0-9]*)/g, (match, name) => aliases.get(name) ?? match);
  if (Array.isArray(value)) return value.map(item => substitute(item, aliases));
  if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, substitute(v, aliases)]));
  return value;
}

for (const scenario of scenarios) {
  test(`store contract: ${scenario.name}`, async () => {
    const store = new MemoryStore('C');
    const aliases = new Map([['C', 'C'], ['S1', 'S1'], ['S2', 'S2']]);
    const saved = new Map<string, unknown>();
    for (const step of scenario.steps) {
      if (step.begin) {
        aliases.set(step.begin, step.begin);
        let outcome = 'ok';
        try { store.begin(step.begin, step.text); } catch (error) { outcome = error instanceof StoreError ? error.code : String(error); }
        assert.equal(outcome, step.expect ?? 'ok', `begin ${step.begin}`);
        continue;
      }
      if (step.finish) { store.runs.get(step.finish)!.status = step.status; continue; }
      const [, method] = step.call.split('.');
      let outcome = 'ok';
      let result: unknown;
      try { result = await (store as any)[method](...(substitute(step.args, aliases) as unknown[])); }
      catch (error) { outcome = error instanceof StoreError ? error.code : String(error); }
      assert.equal(outcome, step.expect, `${step.call} ${JSON.stringify(step.args).slice(0, 80)}`);
      if (step.save) saved.set(step.save, result);
      if (step.equals) assert.deepEqual(result, saved.get(step.equals));
      if (step.length !== undefined) assert.equal((result as unknown[]).length, step.length);
      if (step.present) assert.notEqual((result as Record<string, unknown>)[step.present], null, `${step.call} ${step.present}`);
    }
  });
}
