import assert from 'node:assert/strict';
import { test } from 'node:test';
import { cardSummary } from '../src/ledger/context.ts';
import type { FootprintRequest } from '../src/ports.ts';
import { proposeBackfillTool } from '../src/scenes/ledger/tools/backfill.ts';
import type { ToolContext } from '../src/tools/support/sceneTool.ts';

const now = Date.UTC(2026, 11, 25, 12, 0);
const at = (hour: number, minute = 0) => Date.UTC(2026, 11, 25, hour - 9, minute);

function context(recallFootprint?: ToolContext['host']['recallFootprint'], ledgerId: string | null = 'L1'): ToolContext {
  return {
    reader: { ledger: async () => ({ id: 'L1', name: '大阪', defaultCurrency: 'JPY' }) } as never,
    env: { now, actorId: 'A', locale: 'zh-CN', timeZone: 'Asia/Tokyo' },
    conversationId: 'C', runId: 'R', ledgerId, signal: new AbortController().signal, toolCallId: 't',
    host: { recallFootprint }, turn: { nearbySearched: false },
  };
}

const device = (asked: FootprintRequest[], reply: unknown) => async (request: FootprintRequest) => { asked.push(request); return reply; };
const ok = {
  status: 'ok',
  stays: [
    { start: at(15, 20), end: at(15, 55), latitude: 34.6720, longitude: 135.5010, area: '心斋桥', places: [
      { placeId: 'far', name: 'Far Cafe', latitude: 34.6740, longitude: 135.5030, category: 'drinks' },
      { placeId: 'pablo', name: 'Pablo 心斋桥本店', latitude: 34.6721, longitude: 135.5011, category: 'desserts' },
      { placeId: 'odd', name: 'Odd', latitude: 34.6722, longitude: 135.5012, category: 'not-a-category' },
    ] },
    { start: at(9, 5), end: at(9, 40), latitude: 34.6650, longitude: 135.5000, area: '难波', places: [] },
  ],
  recorded: [{ start: at(12, 10), end: at(13, 5), merchant: '一兰拉面', amount: '2400', currency: 'JPY' }],
};

async function run(args: unknown, ctx: ToolContext) {
  try { await proposeBackfillTool.validate?.(args, ctx); } catch (error) { return { error: (error as Error).message }; }
  return await proposeBackfillTool.run!(args, ctx) as { text?: string; card?: string; cardKind?: string; error?: string };
}

test('the device is asked for this ledger\'s unrecorded stays and the card carries them, nearest place first', async () => {
  const asked: FootprintRequest[] = [];
  const result = await run({ from: '2026-12-25T00:00', to: '2026-12-25T21:00' }, context(device(asked, ok)));
  assert.deepEqual(asked, [{ fromMs: at(0), toMs: at(21), need: 'backfill', ledgerId: 'L1' }]);
  assert.equal(result.cardKind, 'expenseBackfill');
  const card = JSON.parse(result.card!);
  assert.equal(card.currency, 'JPY');
  assert.deepEqual(card.stays[0].places.map((place: { placeId: string }) => place.placeId), ['pablo', 'odd', 'far']);
  assert.equal(card.stays[0].places[1].category, undefined);
  assert.equal(card.recorded[0].merchant, '一兰拉面');
  const text = JSON.parse(result.text!);
  assert.deepEqual(text.stays.map((stay: { from: string; likely?: string }) => [stay.from, stay.likely]), [['2026-12-25 Fri 15:20', 'Pablo 心斋桥本店'], ['2026-12-25 Fri 09:05', undefined]]);
  assert.equal(text.already_recorded, 1);
  assert.doesNotMatch(result.text!, /34\.67|135\.50/);
});

test('nothing missing, footprint off or a broken reply give the model a note and no card', async () => {
  const none = await run({ from: '2026-12-25T00:00', to: '2026-12-25T21:00' }, context(device([], { ...ok, stays: [] })));
  assert.equal(none.card, undefined);
  assert.match(none.text!, /nothing_missing/);
  const off = await run({ from: '2026-12-25T00:00', to: '2026-12-25T21:00' }, context(device([], { status: 'off' })));
  assert.match(off.text!, /"off"/);
  const broken = await run({ from: '2026-12-25T00:00', to: '2026-12-25T21:00' }, context(device([], { status: 'ok', stays: [{ start: 2, end: 1 }] })));
  assert.match(broken.text!, /"failed"/);
});

test('times must be local and in order, and only a ledger chat can backfill', async () => {
  assert.ok((await run({ from: 'today', to: '2026-12-25T21:00' }, context(device([], ok)))).error);
  assert.ok((await run({ from: '2026-12-25T21:00', to: '2026-12-25T09:00' }, context(device([], ok)))).error);
  assert.ok((await run({ from: '2026-12-25T00:00', to: '2026-12-25T21:00' }, context(device([], ok), null))).error);
});

test('the agent sees how many stays the card listed and what the user did with it', () => {
  assert.equal(cardSummary('expenseBackfill', JSON.stringify({ stays: [{}, {}, {}] })), '3 stays to fill in');
  assert.equal(cardSummary('expenseBackfill', JSON.stringify({ stays: [{}, {}], outcome: { created: ['1'], undone: true } })), '2 stays to fill in; recorded 1; undone by the user');
});
