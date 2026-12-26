import assert from 'node:assert/strict';
import { test } from 'node:test';

import { footprintPlacesTool, MAX_POINTS, readFootprintTool } from '../src/modes/code/footprint.ts';
import { replTool } from '../src/modes/code/repl.ts';
import type { FootprintRequest } from '../src/ports.ts';
import { askPlaceTool } from '../src/tools/ask.ts';
import type { SceneTool, ToolContext } from '../src/tools/support/sceneTool.ts';
import { quickjsCode } from './support/quickjsCode.ts';

const now = Date.UTC(2026, 11, 25, 6, 0);
const at = (hour: number, minute = 0, second = 0) => Date.UTC(2026, 11, 25, hour - 9, minute, second);

function context(recallFootprint?: ToolContext['host']['recallFootprint'], code?: ToolContext['host']['code']): ToolContext {
  return {
    reader: {} as never,
    env: { now, actorId: 'A', locale: 'zh-CN', timeZone: 'Asia/Tokyo' },
    conversationId: 'C', runId: 'R', ledgerId: 'L', signal: new AbortController().signal, toolCallId: 't',
    host: { recallFootprint, code }, turn: { nearbySearched: false },
  };
}

async function run(tool: SceneTool, args: unknown, ctx: ToolContext) {
  try { await tool.validate?.(args, ctx); } catch (error) { return { error: (error as Error).message }; }
  return await tool.run!(args, ctx) as { text?: string; card?: string; error?: string };
}

// The phone records only while moving: walking to lunch, then nothing for 55 minutes at the table, then walking on.
const track = [
  { t: at(11, 50), latitude: 34.6650, longitude: 135.5000, accuracy: 10 },
  { t: at(12, 0), latitude: 34.6670, longitude: 135.5007, accuracy: 10 },
  { t: at(12, 10, 30), latitude: 34.6687, longitude: 135.5013, accuracy: 8 },
  { t: at(13, 5), latitude: 34.6688, longitude: 135.5014, accuracy: 9 },
  { t: at(13, 15), latitude: 34.6720, longitude: 135.5010, accuracy: 15 },
];
const lunchPlaces = [
  { placeId: 'far', name: 'Kani Doraku', latitude: 34.6690, longitude: 135.5030 },
  { placeId: 'near', name: 'Ichiran Dotonbori', address: '7-18 Sohemoncho', latitude: 34.6688, longitude: 135.5014 },
];

function device(asked: FootprintRequest[]) {
  return async (request: FootprintRequest) => {
    asked.push(request);
    if (request.need === 'track') return { status: 'ok', points: [...track].reverse(), visits: [] };
    if (request.need !== 'places') return { status: 'failed' };
    return { status: 'ok', stays: request.spots.map(spot => ({ start: spot.fromMs, end: spot.toMs, latitude: spot.latitude, longitude: spot.longitude,
      area: spot.latitude > 34.668 ? 'Dotonbori' : 'Namba',
      places: spot.latitude > 34.668 ? lunchPlaces : [{ placeId: 'cafe', name: 'Brooklyn Roasting', latitude: 34.6651, longitude: 135.5001 }] })) };
  };
}

test('read_footprint returns every point oldest first in local time, with no stop detection of its own', async () => {
  const asked: FootprintRequest[] = [];
  const result = await run(readFootprintTool, { from: '2026-12-25T11:00', to: '2026-12-25T15:00' }, context(device(asked)));
  assert.deepEqual(asked, [{ need: 'track', fromMs: at(11), toMs: at(15) }]);
  const seen = JSON.parse(result.text!);
  assert.equal(seen.time_zone, 'Asia/Tokyo');
  assert.deepEqual(seen.points.map((point: { time: string }) => point.time),
    ['2026-12-25T11:50:00', '2026-12-25T12:00:00', '2026-12-25T12:10:30', '2026-12-25T13:05:00', '2026-12-25T13:15:00']);
  assert.deepEqual(seen.points[2], { time: '2026-12-25T12:10:30', ms: at(12, 10, 30), latitude: 34.6687, longitude: 135.5013, accuracy_m: 8 });
});

test('a script finds a stop the phone recorded only as a gap, and footprint_places puts its places on a pick card grouped by stop', async () => {
  const asked: FootprintRequest[] = [];
  const ctx = context(device(asked), quickjsCode());
  const script = `
const { points } = tools.read_footprint({ from: '2026-12-25T11:00', to: '2026-12-25T15:00' });
const meters = (a, b) => Math.hypot((a.latitude - b.latitude) * 111195, (a.longitude - b.longitude) * 111195 * Math.cos(a.latitude * Math.PI / 180));
const stops = [];
for (let i = 1; i < points.length; i++) {
  const [a, b] = [points[i - 1], points[i]];
  if (b.ms - a.ms >= 5 * 60000 && meters(a, b) < 150) stops.push({ from: a.time.slice(0, 16), to: b.time.slice(0, 16), latitude: a.latitude, longitude: a.longitude });
}
const found = tools.footprint_places({ spots: stops });
return tools.ask_place({ question: '刚才在哪吃的？', refs: found.stops[0].places.map(place => place.ref) });`;
  try {
    const outcome = await replTool([readFootprintTool, footprintPlacesTool, askPlaceTool]).run!({ code: script }, ctx);
    assert.ok('text' in outcome, JSON.stringify(outcome));
    assert.deepEqual(asked[1], { need: 'places', spots: [{ fromMs: at(12, 10), toMs: at(13, 5), latitude: 34.6687, longitude: 135.5013 }] });
    const card = JSON.parse(outcome.card!);
    assert.deepEqual(card.places.map((place: { placeId: string }) => place.placeId), ['near', 'far']);
    assert.deepEqual(card.stays, [{ start: at(12, 10), end: at(13, 5), area: 'Dotonbori', refs: [1, 2] }]);
  } finally {
    for (const end of ctx.turn.onEnd ?? []) end();
  }
});

test('footprint_places numbers places nearest first within each stop and keeps coordinates from the model', async () => {
  const ctx = context(device([]));
  const result = await run(footprintPlacesTool, { spots: [
    { from: '2026-12-25T12:10', to: '2026-12-25T13:05', latitude: 34.6687, longitude: 135.5013 },
    { from: '2026-12-25T09:40', to: '2026-12-25T10:20', latitude: 34.6650, longitude: 135.5000 },
  ] }, ctx);
  const seen = JSON.parse(result.text!);
  assert.deepEqual(seen.stops.map((stop: { from: string; to: string; minutes: number; area: string }) => [stop.from, stop.to, stop.minutes, stop.area]),
    [['2026-12-25 Fri 12:10', '13:05', 55, 'Dotonbori'], ['2026-12-25 Fri 09:40', '10:20', 40, 'Namba']]);
  assert.deepEqual(seen.stops.flatMap((stop: { places: { ref: number; name: string }[] }) => stop.places.map(place => [place.ref, place.name])),
    [[1, 'Ichiran Dotonbori'], [2, 'Kani Doraku'], [3, 'Brooklyn Roasting']]);
  assert.doesNotMatch(result.text!, /latitude|longitude|34\.66/);
  const card = JSON.parse((await run(askPlaceTool, { question: 'Where?', refs: [3, 1] }, ctx)).card!);
  assert.deepEqual(card.stays.map((stay: { refs: number[] }) => stay.refs), [[1], [3]]);
});

test('footprint off, a broken reply, too many points or a bad window tell the script what to do', async () => {
  const window = { from: '2026-12-25T11:00', to: '2026-12-25T15:00' };
  assert.match(JSON.parse((await run(readFootprintTool, window, context(async () => ({ status: 'off' })))).text!).note, /Ask the user in text/);
  assert.equal(JSON.parse((await run(readFootprintTool, window, context(async () => ({ status: 'ok', points: 'x' })))).text!).status, 'failed');
  assert.match((await run(readFootprintTool, window, context(async () => ({ status: 'too_many' })))).error!, new RegExp(`More than ${MAX_POINTS} points.*shorter ranges`));
  assert.equal(JSON.parse((await run(footprintPlacesTool, { spots: [{ ...window, latitude: 34.6, longitude: 135.5 }] }, context(async () => ({ status: 'ok', stays: 'x' })))).text!).status, 'failed');
  const none = context(async () => ({ status: 'ok', points: [], visits: [] }));
  assert.match((await run(askPlaceTool, { question: 'Where?', refs: [1, 2] }, none)).error!, /footprint_places/);
  assert.match((await run(readFootprintTool, { from: '2026-12-25T15:00', to: '2026-12-25T11:00' }, none)).error!, /after/);
  assert.match((await run(readFootprintTool, { from: 'yesterday', to: '2026-12-25T11:00' }, none)).error!, /local time/);
  assert.match((await run(readFootprintTool, { from: '2026-10-01T00:00', to: '2026-12-25T11:00' }, none)).error!, /31 days/);
  assert.match((await run(footprintPlacesTool, { spots: [] }, none)).error!, /1 to 6/);
  assert.match((await run(footprintPlacesTool, { spots: [{ ...window, latitude: 'x', longitude: 135 }] }, none)).error!, /latitude from read_footprint/);
});
