import { localTime } from '../../../context/tags.ts';
import { StoreError } from '../../../errors.ts';
import { CATEGORY_IDS } from '../../../ledger/context.ts';
import type { FootprintRequest } from '../../../ports.ts';
import { distanceM } from '../../../tools/nearby.ts';
import { parseExpenseDate } from '../../../tools/support/dates.ts';
import { type SceneTool, type ToolContext, ToolRejection } from '../../../tools/support/sceneTool.ts';

interface BackfillPlace { placeId: string; name: string; address?: string; latitude: number; longitude: number; category?: string }
interface BackfillStay { start: number; end: number; latitude: number; longitude: number; area?: string; places: BackfillPlace[] }
interface RecordedStay { start: number; end: number; merchant: string; amount: string; currency: string }

type BackfillResponse = { status: 'ok'; stays: BackfillStay[]; recorded: RecordedStay[] } | { status: 'off' | 'failed' };

export const MAX_BACKFILL_STAYS = 10;
const MAX_PLACES = 8, CARD_PLACES = 5, MAX_RECORDED = 60;

// Device replies are untrusted; keep bounded fields only.
export function parseBackfillResponse(input: unknown): BackfillResponse {
  const bad = (): never => { throw new StoreError('invalidMessage'); };
  const object = (value: unknown): Record<string, unknown> => value != null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : bad();
  const number = (value: unknown, min: number, max: number): number => typeof value === 'number' && Number.isFinite(value) && value >= min && value <= max ? value : bad();
  const string = (value: unknown, max: number): string => typeof value === 'string' && value.trim().length > 0 && value.length <= max ? value : bad();
  const list = (value: unknown, max: number): unknown[] => value == null ? [] : Array.isArray(value) && value.length <= max ? value : bad();
  const time = (raw: Record<string, unknown>) => {
    const start = number(raw.start, 0, 8.64e15), end = number(raw.end, 0, 8.64e15);
    return end < start ? bad() : { start, end };
  };
  const value = object(input);
  if (value.status === 'off' || value.status === 'failed') return { status: value.status };
  if (value.status !== 'ok') return bad();
  const stays = list(value.stays, MAX_BACKFILL_STAYS).map(raw => {
    const stay = object(raw);
    return {
      ...time(stay), latitude: number(stay.latitude, -90, 90), longitude: number(stay.longitude, -180, 180),
      area: stay.area == null ? undefined : string(stay.area, 200),
      places: list(stay.places, MAX_PLACES).map(item => {
        const place = object(item);
        const category = typeof place.category === 'string' && CATEGORY_IDS.includes(place.category) ? place.category : undefined;
        return { placeId: string(place.placeId, 300), name: string(place.name, 200), address: place.address == null ? undefined : string(place.address, 500),
          latitude: number(place.latitude, -90, 90), longitude: number(place.longitude, -180, 180), category };
      }),
    };
  });
  const recorded = list(value.recorded, MAX_RECORDED).map(raw => {
    const item = object(raw);
    const currency = string(item.currency, 3);
    return { ...time(item), merchant: string(item.merchant, 200), amount: /^-?\d{1,15}(\.\d{1,4})?$/.test(String(item.amount)) ? String(item.amount) : bad(), currency };
  });
  return { status: 'ok', stays, recorded };
}

const notes = {
  off: 'Footprint is off or has no data on this device. Say that backfilling needs the footprint, and offer to record what the user remembers.',
  failed: 'Reading the footprint failed. Say so briefly and offer to record what the user remembers; do not retry in this message.',
  empty: 'Every stay in this range already has an expense near it, or there were no stays away from home. Say so briefly.',
  card: 'A backfill card now lists these stays with their likeliest place; the user types each amount on it and unticks the ones without spending. Do not ask for amounts in text and do not call propose_expense for them.',
};

function window(args: Record<string, unknown>, context: ToolContext): FootprintRequest {
  const parse = (key: string) => {
    const raw = args[key];
    const ms = typeof raw === 'string' ? parseExpenseDate(raw, context.env.timeZone) : null;
    if (ms == null) throw new ToolRejection(`${key} must be a local time like 2026-12-25T00:00.`);
    return ms;
  };
  const fromMs = parse('from'), toMs = parse('to');
  if (toMs <= fromMs) throw new ToolRejection('to must be after from.');
  if (!context.ledgerId) throw new ToolRejection('Backfilling works in a ledger chat.');
  return { fromMs, toMs, need: 'backfill', ledgerId: context.ledgerId };
}

export const proposeBackfillTool: SceneTool = {
  readOnly: false,
  endsTurn: true,
  definition: {
    name: 'propose_backfill',
    execution: 'client',
    label: 'Check your footprint',
    description: 'Show a card listing the places the user stayed in a time range that have no expense yet, so they can fill in the amounts.',
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['from', 'to'],
      properties: {
        from: { type: 'string', description: 'Start, local time yyyy-MM-ddTHH:mm.' },
        to: { type: 'string', description: 'End, local time yyyy-MM-ddTHH:mm.' },
      },
    },
    instructions: `Use only when the user asks to fill in what they did not record from their footprint ("按足迹把今天没记的补上", "add what I missed today"). Choose the range from their words: "today" is 00:00 until now. The device leaves out stays that already have an expense within 10 minutes, home, transit and overnight stays, and keeps the newest ${MAX_BACKFILL_STAYS}. Say one short line before calling it; the card is the rest of the reply.`,
  },
  validate: (args, context) => { window(args as Record<string, unknown>, context); },
  run: async (args, context) => {
    let request: FootprintRequest;
    try { request = window(args as Record<string, unknown>, context); } catch (error) {
      if (error instanceof ToolRejection) return { error: error.message };
      throw error;
    }
    if (!context.host.recallFootprint) return { error: 'The footprint is not available here. Offer to record what the user remembers.' };
    let response: BackfillResponse;
    try { response = parseBackfillResponse(await context.host.recallFootprint(request, context.toolCallId, context.signal)); } catch (error) {
      if (context.signal.aborted) throw error;
      response = { status: 'failed' };
    }
    if (response.status !== 'ok') return { text: JSON.stringify({ status: response.status, note: notes[response.status] }) };
    const recorded = response.recorded.length;
    if (response.stays.length === 0) return { text: JSON.stringify({ status: 'nothing_missing', recorded, note: notes.empty }) };
    const ledger = await context.reader.ledger(context.ledgerId!);
    const stays = response.stays.map(stay => ({
      start: stay.start, end: stay.end, area: stay.area,
      places: stay.places.map(place => ({ ...place, distanceM: Math.round(distanceM(stay, place)) })).sort((a, b) => a.distanceM - b.distanceM).slice(0, CARD_PLACES),
    }));
    const clock = (ms: number) => localTime(ms, context.env.timeZone).replace(/ [+-]\d\d:\d\d$/, '');
    const text = JSON.stringify({
      source: 'Footprint on this device; nearby places from Apple Maps',
      stays: stays.map((stay, index) => ({ stay: index + 1, from: clock(stay.start), to: clock(stay.end).slice(-5), minutes: Math.round((stay.end - stay.start) / 60_000),
        area: stay.area, likely: stay.places[0]?.name })),
      already_recorded: recorded,
      note: notes.card,
    });
    const card = { currency: String(ledger?.defaultCurrency ?? ''), stays, recorded: response.recorded };
    return { text, card: JSON.stringify(card), cardKind: 'expenseBackfill' };
  },
};
