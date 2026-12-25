import { localTime } from '../../../context/tags.ts';
import { keepTurnPlaces, numberCard } from '../../../tools/support/turnPlaces.ts';
import { StoreError } from '../../../errors.ts';
import type { FootprintRequest } from '../../../ports.ts';
import { distanceM } from '../../../tools/nearby.ts';
import { parseExpenseDate } from '../../../tools/support/dates.ts';
import { type SceneTool, type ToolContext, ToolRejection, type TurnPlace, type TurnStay } from '../../../tools/support/sceneTool.ts';

interface RecalledPlace { placeId: string; name: string; address?: string; latitude: number; longitude: number }
interface RecalledStay { start: number; end: number; latitude: number; longitude: number; area?: string; places: RecalledPlace[] }

export type FootprintResponse = { status: 'ok'; stays: RecalledStay[]; more: boolean } | { status: 'off' | 'failed' };

export const MAX_STAYS = 20;
const MAX_PLACES = 8;

// Device replies are untrusted; keep bounded fields only.
export function parseFootprintResponse(input: unknown): FootprintResponse {
  const bad = (): never => { throw new StoreError('invalidMessage'); };
  const object = (value: unknown): Record<string, unknown> => value != null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : bad();
  const number = (value: unknown, min: number, max: number): number => typeof value === 'number' && Number.isFinite(value) && value >= min && value <= max ? value : bad();
  const string = (value: unknown, max: number): string => typeof value === 'string' && value.trim().length > 0 && value.length <= max ? value : bad();
  const value = object(input);
  if (value.status === 'off' || value.status === 'failed') return { status: value.status };
  if (value.status !== 'ok' || !Array.isArray(value.stays) || value.stays.length > MAX_STAYS) return bad();
  const stays = (value.stays as unknown[]).map(raw => {
    const stay = object(raw);
    const places = stay.places == null ? [] : Array.isArray(stay.places) && stay.places.length <= MAX_PLACES ? stay.places as unknown[] : bad();
    const start = number(stay.start, 0, 8.64e15), end = number(stay.end, 0, 8.64e15);
    if (end < start) bad();
    return {
      start, end, latitude: number(stay.latitude, -90, 90), longitude: number(stay.longitude, -180, 180),
      area: stay.area == null ? undefined : string(stay.area, 200),
      places: places.map(item => {
        const place = object(item);
        return { placeId: string(place.placeId, 300), name: string(place.name, 200), address: place.address == null ? undefined : string(place.address, 500),
          latitude: number(place.latitude, -90, 90), longitude: number(place.longitude, -180, 180) };
      }),
    };
  });
  return { status: 'ok', stays, more: value.more === true };
}

const notes = {
  off: 'Footprint is off or has no data on this device. Ask the user in text where it was; do not guess a place.',
  failed: 'Reading the footprint failed. Ask the user in text where it was; do not retry in this message.',
  empty: 'No stays in this range. Say so briefly, then ask in text where it was, or widen the range once if their words allow it.',
  lookup: 'Put the 2 to 5 likeliest places on ask_place by ref, across stays when unsure which stay they mean; the card groups them by stay. Do not list them in text.',
  list: 'Answer from these stays. Do not record anything unless the user asks.',
};

type RecallRequest = FootprintRequest & { need: 'lookup' | 'list' };

export function footprintResult(request: RecallRequest, response: FootprintResponse, timeZone: string, firstRef = 1): { text: string; stays: TurnStay[]; places: TurnPlace[] } {
  if (response.status !== 'ok') return { text: JSON.stringify({ status: response.status, note: notes[response.status] }), stays: [], places: [] };
  let next = firstRef;
  const places: TurnPlace[] = [];
  const stays: TurnStay[] = response.stays.map(stay => {
    const nearby = stay.places.map(place => ({ ...place, distanceM: Math.round(distanceM(stay, place)) })).sort((a, b) => a.distanceM - b.distanceM);
    const refs = nearby.map(place => {
      const ref = next++;
      places.push({ ref, ...place });
      return ref;
    });
    return { start: stay.start, end: stay.end, area: stay.area, refs };
  });
  const clock = (ms: number) => localTime(ms, timeZone).replace(/ [+-]\d\d:\d\d$/, '');
  const text = JSON.stringify({
    source: 'Footprint on this device; nearby places from Apple Maps',
    stays: stays.map((stay, index) => ({
      stay: index + 1, from: clock(stay.start), to: clock(stay.end).slice(-5), minutes: Math.round((stay.end - stay.start) / 60_000), area: stay.area,
      places: request.need === 'lookup' ? stay.refs.map(ref => {
        const place = places.find(item => item.ref === ref)!;
        return { ref, name: place.name, distance_m: place.distanceM };
      }) : undefined,
    })),
    more_before: response.more || undefined,
    note: stays.length === 0 ? notes.empty : response.more ? `${notes[request.need]} Older stays in this range were left out; narrow the range to see them.` : notes[request.need],
  });
  return { text, stays, places };
}

function window(args: Record<string, unknown>, context: ToolContext): RecallRequest {
  const parse = (key: string) => {
    const raw = args[key];
    const ms = typeof raw === 'string' ? parseExpenseDate(raw, context.env.timeZone) : null;
    if (ms == null) throw new ToolRejection(`${key} must be a local time like 2026-12-25T12:00.`);
    return ms;
  };
  const fromMs = parse('from'), toMs = parse('to');
  if (toMs <= fromMs) throw new ToolRejection('to must be after from.');
  const need = args.need === 'list' ? 'list' : 'lookup';
  return { fromMs, toMs, need };
}

export const recallFootprintTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'recall_footprint',
    execution: 'client',
    label: 'Check your footprint',
    description: 'List where the user stayed in a past time range, from the footprint this device records, with nearby places for each stay.',
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['from', 'to', 'need'],
      properties: {
        from: { type: 'string', description: 'Start, local time yyyy-MM-ddTHH:mm.' },
        to: { type: 'string', description: 'End, local time yyyy-MM-ddTHH:mm.' },
        need: { type: 'string', enum: ['lookup', 'list'], description: 'lookup: the user wants to pin down a place they were at (to record it); adds nearby places with refs. list: only which stays there were.' },
      },
    },
    instructions: `Use when the user refers to a place they were at earlier ("the place I just ate at", "that café yesterday afternoon", "where did I go yesterday"). Choose the range from their words and the current time: "just now" is the last few hours, "yesterday afternoon" is 12:00 to 18:00 yesterday. Stays come newest first, at most ${MAX_STAYS}.
For lookup, follow with ask_place on refs from this result; the user's pick comes back as their next message, then record the expense there. For where they are right now, use search_nearby_places instead.`,
  },
  validate: (args, context) => { window(args as Record<string, unknown>, context); },
  run: async (args, context) => {
    let request: RecallRequest;
    try { request = window(args as Record<string, unknown>, context); } catch (error) {
      if (error instanceof ToolRejection) return { error: error.message };
      throw error;
    }
    if (!context.host.recallFootprint) return { error: 'The footprint is not available here. Ask the user in text where it was.' };
    let response: FootprintResponse;
    try { response = parseFootprintResponse(await context.host.recallFootprint(request, context.toolCallId, context.signal)); } catch (error) {
      if (context.signal.aborted) throw error;
      response = { status: 'failed' };
    }
    const result = numberCard(context.turn, first => footprintResult(request, response, context.env.timeZone, first), shown => shown.places.map(place => place.ref));
    if (request.need === 'lookup' && result.places.length > 0) {
      context.turn.nearby = { backend: 'mapkit', places: result.places, stays: result.stays };
      keepTurnPlaces(context.turn, result.places.map(place => ({ ref: place.ref, provider: 'apple' as const, placeId: place.placeId, name: place.name,
        address: place.address, latitude: place.latitude, longitude: place.longitude })));
    }
    return { text: result.text };
  },
};
