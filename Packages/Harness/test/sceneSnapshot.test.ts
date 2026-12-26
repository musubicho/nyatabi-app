import assert from 'node:assert/strict';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { chatToolDefinitions, formToolDefinitions } from '../src/index.ts';
import { expenseFormPrompt } from '../src/scenes/form/expense.ts';
import { ledgerFormPrompt } from '../src/scenes/form/ledger.ts';
import { planFormPrompt } from '../src/scenes/form/plan.ts';
import { chatSystemPrompt } from '../src/scenes/index.ts';
import type { ModeName } from '../src/modes/index.ts';
import { receiptPrompt } from '../src/scenes/receipt/scene.ts';

const fixturePath = fileURLToPath(new URL('./fixtures/scene-snapshot.json', import.meta.url));
const chatKinds = ['trip', 'ledger', 'home', 'group'] as const;
const formKinds = ['ledger', 'plan', 'receipt', 'expense'] as const;
const flags = [false, true];

function capture(): Record<string, unknown> {
  const snapshot: Record<string, unknown> = {};
  for (const kind of chatKinds) for (const mode of (kind === 'group' ? ['code'] : ['classic', 'code']) as ModeName[]) {
    // The group chat lists its own tools, so it has one snapshot; the others have one per mode.
    const tag = kind === 'group' ? '' : `|mode=${mode}`;
    for (const webSearch of flags) for (const reference of flags) for (const readOnly of flags) for (const cloudEnabled of flags) {
      const key = `${kind}|webSearch=${webSearch}|reference=${reference}|readOnly=${readOnly}|cloud=${cloudEnabled}${tag}`;
      snapshot[`chatPrompt|${key}`] = chatSystemPrompt(kind, webSearch, reference, readOnly, cloudEnabled, mode);
    }
    for (const reference of flags) for (const readOnly of flags) for (const cloudEnabled of flags) {
      const key = `${kind}|reference=${reference}|readOnly=${readOnly}|cloud=${cloudEnabled}${tag}`;
      snapshot[`chatTools|${key}`] = JSON.stringify(chatToolDefinitions(kind, reference, readOnly, cloudEnabled, mode));
    }
  }
  for (const kind of formKinds) {
    for (const trip of flags) snapshot[`formTools|${kind}|trip=${trip}`] = JSON.stringify(formToolDefinitions(kind, trip));
  }
  for (const value of flags) {
    snapshot[`ledgerFormPrompt|${value}`] = ledgerFormPrompt(value);
    snapshot[`receiptPrompt|${value}`] = receiptPrompt(value);
    snapshot[`expenseFormPrompt|${value}`] = expenseFormPrompt(value);
  }
  snapshot['planFormPrompt|empty'] = planFormPrompt({});
  snapshot['planFormPrompt|full'] = planFormPrompt({ startsOn: '2026-03-01', endsOn: '2026-03-09', timeZone: 'Asia/Tokyo' });
  return snapshot;
}

test('scene prompts and tool definitions match the snapshot', () => {
  const snapshot = capture();
  if (process.env.UPDATE_SCENE_SNAPSHOT === '1') {
    mkdirSync(dirname(fixturePath), { recursive: true });
    writeFileSync(fixturePath, `${JSON.stringify(snapshot, null, 2)}\n`);
    return;
  }
  assert.ok(existsSync(fixturePath));
  assert.deepStrictEqual(snapshot, JSON.parse(readFileSync(fixturePath, 'utf8')));
});
