import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { UserLocation } from '../src/context/location.ts';
import { toolDefinitions } from '../src/scenes/index.ts';
import { readExpensesTool } from '../src/modes/code/readExpenses.ts';
import { RETURNS } from '../src/modes/code/returns.ts';
import { getCurrentLocationTool } from '../src/tools/location.ts';
import { searchNearbyPlacesTool } from '../src/tools/nearby.ts';
import type { SceneTool, ToolContext } from '../src/tools/support/sceneTool.ts';
import { analysisContext } from './support/analysisFacts.ts';
import { schemaProblems } from './support/schemaCheck.ts';

const now = Date.now();
const here: UserLocation = { status: 'available', latitude: 35.0037, longitude: 135.7788, accuracyM: 20, capturedAt: now };

function context(host: ToolContext['host'] = {}): ToolContext {
  const { reader, env } = analysisContext();
  return { reader, env, conversationId: '2', runId: 'R', ledgerId: '1', signal: new AbortController().signal, toolCallId: 'c', location: here,
    host, turn: { nearbySearched: false, locationRequest: Promise.resolve(here) } };
}

async function check(tool: SceneTool, args: unknown, host?: ToolContext['host']) {
  const returns = RETURNS[tool.definition.name];
  assert.ok(returns, `${tool.definition.name} declares returns`);
  const outcome = await tool.run!(args, context(host));
  assert.ok('text' in outcome, `${tool.definition.name}: ${JSON.stringify(outcome)}`);
  let value: unknown = outcome.text;
  try { value = JSON.parse(outcome.text); } catch { /* plain text */ }
  assert.deepEqual(schemaProblems(value, returns as never), [], tool.definition.name);
}

test('every read result matches the returns schema its function declares', async () => {
  await check(readExpensesTool, {});
  await check(getCurrentLocationTool, {}, { requestLocation: async () => here });
  const candidates = [{ placeId: 'A', name: 'Cafe', address: '1 Road', latitude: 35.0038, longitude: 135.7789, rating: 4.5, reviewCount: 10, openNow: true, ref: 1 }];
  await check(searchNearbyPlacesTool, { query: 'cafe', need: 'recommend' },
    { searchNearby: async () => ({ status: 'ok', backend: 'lite', fetchedAt: now, summary: 'Good at [0].', candidates }) });
  await check(searchNearbyPlacesTool, { query: 'cafe', need: 'recommend' }, { searchNearby: async () => ({ status: 'quota_exceeded', remaining: 0 }) });
});

test('the script declarations spell out every return type', () => {
  const definitions = toolDefinitions('trip');
  const description = definitions.map(tool => tool.description).join('\n');
  assert.doesNotMatch(description, /\): any;/);
  assert.match(description, /\n  read_expenses\(args\?: [\s\S]*?\): \{\n\s+time_zone: string;/);
});