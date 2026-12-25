import assert from 'node:assert/strict';
import { test } from 'node:test';
import type { FootprintRequest } from '../src/ports.ts';
import { recallFootprintTool } from '../src/scenes/ledger/tools/footprint.ts';
import { askPlaceTool } from '../src/tools/ask.ts';
import type { ToolContext } from '../src/tools/support/sceneTool.ts';

const now = Date.UTC(2026, 11, 25, 6, 0);
const at = (hour: number, minute = 0) => Date.UTC(2026, 11, 25, hour - 9, minute);

function context(recallFootprint?: ToolContext['host']['recallFootprint']): ToolContext {
  return {
    reader: {} as never,
    env: { now, actorId: 'A', locale: 'zh-CN', timeZone: 'Asia/Tokyo' },
    conversationId: 'C', runId: 'R', ledgerId: 'L', signal: new AbortController().signal, toolCallId: 't',
    host: { recallFootprint }, turn: { nearbySearched: false },
  };
}

// Two stays: lunch near Dotonbori (newest) and a morning coffee near Namba.
const device = (asked: FootprintRequest[]) => async (request: FootprintRequest) => {
  asked.push(request);
  return { status: 'ok', stays: [
    { start: at(12, 10), end: at(13, 5), latitude: 34.6687, longitude: 135.5013, area: 'Dotonbori', places: [
      { placeId: 'far', name: 'Kani Doraku', latitude: 34.6690, longitude: 135.5030 },
      { placeId: 'near', name: 'Ichiran Dotonbori', address: '7-18 Sohemoncho', latitude: 34.6688, longitude: 135.5014 },
    ] },
    { start: at(9, 40), end: at(10, 20), latitude: 34.6650, longitude: 135.5000, area: 'Namba', places: [
      { placeId: 'cafe', name: 'Brooklyn Roasting', latitude: 34.6651, longitude: 135.5001 },
    ] },
  ] };
};

async function run(tool: typeof askPlaceTool, args: unknown, ctx: ToolContext) {
  try { await tool.validate?.(args, ctx); } catch (error) { return { error: (error as Error).message }; }
  return await tool.run!(args, ctx) as { text?: string; card?: string; error?: string };
}

test('recall reads the local window from the device, numbers places nearest first per stay, and keeps coordinates from the model', async () => {
  const asked: FootprintRequest[] = [];
  const ctx = context(device(asked));
  const result = await run(recallFootprintTool, { from: '2026-12-25T11:00', to: '2026-12-25T15:00', need: 'lookup' }, ctx);
  assert.deepEqual(asked, [{ fromMs: at(11), toMs: at(15), need: 'lookup' }]);
  const seen = JSON.parse(result.text!);
  assert.deepEqual(seen.stays.map((stay: { from: string; to: string; minutes: number; area: string }) => [stay.from, stay.to, stay.minutes, stay.area]),
    [['2026-12-25 Fri 12:10', '13:05', 55, 'Dotonbori'], ['2026-12-25 Fri 09:40', '10:20', 40, 'Namba']]);
  assert.deepEqual(seen.stays[0].places.map((place: { ref: number; name: string }) => [place.ref, place.name]), [[1, 'Ichiran Dotonbori'], [2, 'Kani Doraku']]);
  assert.doesNotMatch(result.text!, /latitude|longitude|34\.66/);
});

test('a place card from a recall groups the picked places under their stays', async () => {
  const ctx = context(device([]));
  await run(recallFootprintTool, { from: '2026-12-25T09:00', to: '2026-12-25T15:00', need: 'lookup' }, ctx);
  const result = await run(askPlaceTool, { question: '刚才在哪吃的？', refs: [3, 1] }, ctx);
  assert.equal(result.error, undefined);
  const card = JSON.parse(result.card!);
  assert.deepEqual(card.places.map((place: { placeId: string }) => place.placeId), ['near', 'cafe']);
  assert.deepEqual(card.stays, [{ start: at(12, 10), end: at(13, 5), area: 'Dotonbori', refs: [1] }, { start: at(9, 40), end: at(10, 20), area: 'Namba', refs: [3] }]);
  assert.equal(card.center, undefined);
});

test('recall with footprint off, a broken reply or a bad window tells the model to ask in text', async () => {
  const off = await run(recallFootprintTool, { from: '2026-12-25T11:00', to: '2026-12-25T15:00', need: 'lookup' }, context(async () => ({ status: 'off' })));
  assert.match(JSON.parse(off.text!).note, /Ask the user in text/);
  const broken = await run(recallFootprintTool, { from: '2026-12-25T11:00', to: '2026-12-25T15:00', need: 'lookup' }, context(async () => ({ status: 'ok', stays: 'x' })));
  assert.equal(JSON.parse(broken.text!).status, 'failed');
  const empty = context(async () => ({ status: 'ok', stays: [] }));
  assert.match(JSON.parse((await run(recallFootprintTool, { from: '2026-12-25T11:00', to: '2026-12-25T15:00', need: 'lookup' }, empty)).text!).note, /No stays/);
  assert.match((await run(askPlaceTool, { question: 'Where?', refs: [1, 2] }, empty)).error!, /recall_footprint/);
  assert.match((await run(recallFootprintTool, { from: '2026-12-25T15:00', to: '2026-12-25T11:00', need: 'list' }, empty)).error!, /after/);
  assert.match((await run(recallFootprintTool, { from: 'yesterday', to: '2026-12-25T11:00', need: 'list' }, empty)).error!, /local time/);
});
