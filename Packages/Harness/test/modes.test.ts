import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { replTool } from '../src/modes/code/repl.ts';
import { RETURNS } from '../src/modes/code/returns.ts';
import type { FootprintRequest } from '../src/ports.ts';
import { chatFunctions, toolDefinitions } from '../src/scenes/index.ts';
import { proposeBackfillTool } from '../src/scenes/ledger/tools/backfill.ts';
import { recallFootprintTool } from '../src/scenes/ledger/tools/footprint.ts';
import { askDateTool } from '../src/tools/ask.ts';
import type { ToolContext } from '../src/tools/support/sceneTool.ts';
import { quickjsCode } from './support/quickjsCode.ts';
import { schemaProblems } from './support/schemaCheck.ts';

const at = (hour: number, minute = 0) => Date.UTC(2026, 11, 25, hour - 9, minute);
const stays = [
  { start: at(15, 20), end: at(15, 55), latitude: 34.6720, longitude: 135.5010, area: '心斋桥', places: [
    { placeId: 'pablo', name: 'Pablo 心斋桥本店', latitude: 34.6721, longitude: 135.5011 },
  ] },
  { start: at(9, 5), end: at(9, 40), latitude: 34.6650, longitude: 135.5000, places: [] },
];

function context(host: ToolContext['host'] = {}): ToolContext {
  return {
    reader: { ledger: async () => ({ id: 'L1', name: '大阪', defaultCurrency: 'JPY' }), conversation: async (id: string) => ({ id, scope: 'ledger', ledgerId: 'L1' }) } as never,
    env: { now: Date.UTC(2026, 11, 25, 12), actorId: 'A', locale: 'zh-CN', timeZone: 'Asia/Tokyo' },
    conversationId: 'C', runId: 'R', ledgerId: 'L1', signal: new AbortController().signal, toolCallId: 't', host, turn: { nearbySearched: false },
  };
}

const parsed = (outcome: unknown) => JSON.parse((outcome as { text: string }).text);

test('the footprint, backfill and pick-card results match the return types code mode declares for them', async () => {
  const device = (reply: unknown) => async (_request: FootprintRequest) => reply;
  const window = { from: '2026-12-25T00:00', to: '2026-12-25T21:00' };
  for (const reply of [{ status: 'ok', stays, more: true }, { status: 'off' }]) {
    const outcome = await recallFootprintTool.run!({ ...window, need: 'lookup' }, context({ recallFootprint: device(reply) }));
    assert.deepEqual(schemaProblems(parsed(outcome), RETURNS.recall_footprint as never), [], JSON.stringify(reply));
  }
  for (const reply of [{ status: 'ok', stays, recorded: [] }, { status: 'ok', stays: [], recorded: [] }, { status: 'failed' }]) {
    const outcome = await proposeBackfillTool.run!(window, context({ recallFootprint: device(reply) }));
    assert.deepEqual(schemaProblems(parsed(outcome), RETURNS.propose_backfill as never), [], JSON.stringify(reply));
  }
  const pick = await askDateTool.run!({ question: 'Which day?', dates: ['2026-12-24', '2026-12-25'] }, context());
  assert.deepEqual(schemaProblems(parsed(pick), RETURNS.ask_date as never), []);
});

test('code mode offers main\'s newer tools as script functions; classic offers them as tools beside calculate and the expense queries', () => {
  const functions = chatFunctions('trip').map(tool => tool.definition.name);
  for (const name of ['recall_footprint', 'propose_expense_changes', 'propose_backfill', 'read_expenses']) assert.ok(functions.includes(name), name);
  for (const name of ['calculate', 'query_expenses', 'get_expense']) assert.ok(!functions.includes(name), name);
  assert.deepEqual(toolDefinitions('trip').map(tool => tool.name), ['repl', 'poll']);
  const classic = toolDefinitions('trip', true, false, false, 'classic').map(tool => tool.name);
  for (const name of ['recall_footprint', 'propose_backfill', 'query_expenses', 'get_expense', 'calculate']) assert.ok(classic.includes(name), name);
  assert.ok(!classic.includes('repl') && !classic.includes('read_expenses'));
  assert.deepEqual(toolDefinitions('home', true, false, false, 'classic').map(tool => tool.name).slice(-1), ['calculate']);
  assert.ok(!toolDefinitions('home', true, false, false, 'classic').includes(undefined as never));
});

test('a backfill card made in a script keeps its card kind and ends the reply', async () => {
  const ctx = context({ recallFootprint: async () => ({ status: 'ok', stays, recorded: [] }), code: quickjsCode() });
  try {
    const outcome = await replTool([proposeBackfillTool]).run!({ code: "return tools.propose_backfill({ from: '2026-12-25T00:00', to: '2026-12-25T21:00' }).already_recorded" }, ctx);
    assert.ok('text' in outcome && outcome.cardKind === 'expenseBackfill', JSON.stringify(outcome));
    assert.match((outcome as { text: string }).text, /^Script completed\nResult: 0$/);
    assert.equal(ctx.turn.endsTurn, true);
  } finally {
    for (const end of ctx.turn.onEnd ?? []) end();
  }
});

test('only the mode index imports the classic mode, so deleting classic touches one line outside its directory', () => {
  const src = fileURLToPath(new URL('../src', import.meta.url));
  const files = (dir: string): string[] => readdirSync(dir).flatMap(name => {
    const path = join(dir, name);
    return statSync(path).isDirectory() ? files(path) : path.endsWith('.ts') ? [path] : [];
  });
  const importers = files(src).filter(path => !path.includes('/modes/classic/') && /from '[^']*classic\//.test(readFileSync(path, 'utf8')))
    .map(path => path.slice(src.length + 1));
  assert.deepEqual(importers, ['modes/index.ts']);
});
