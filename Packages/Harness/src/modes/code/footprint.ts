import { localTime } from '../../context/tags.ts';
import { StoreError } from '../../errors.ts';
import { formatISO8601 } from '../../format.ts';
import type { FootprintRequest, FootprintSpot } from '../../ports.ts';
import { distanceM } from '../../tools/nearby.ts';
import { parseExpenseDate } from '../../tools/support/dates.ts';
import { inputObject, invalid, readResult } from '../../tools/support/readResult.ts';
import { type SceneTool, type ToolContext, ToolRejection, type TurnPlace, type TurnStay } from '../../tools/support/sceneTool.ts';
import { keepTurnPlaces, numberCard } from '../../tools/support/turnPlaces.ts';

// Script-only footprint reads: the raw track for the script to find stops in, then Apple Maps places for the stops it picked.
// Points stay inside the script; the model sees only what the script returns.

/** The result stays inside the script, so it can be far larger than a tool result the model reads. */
const MAX_SCRIPT_RESULT_BYTES = 4 * 1024 * 1024;
const MAX_WINDOW_MS = 31 * 86_400_000;
export const MAX_POINTS = 50_000;
export const MAX_SPOTS = 6;
const MAX_PLACES = 8, MAX_VISITS = 500;

const notes = {
  off: 'Footprint is off or has no data on this device. Ask the user in text where it was; do not guess a place.',
  failed: 'Reading the footprint failed. Ask the user in text where it was; do not retry in this message.',
  lookup: 'To record an expense at one of these stops, put the 2 to 5 likeliest places on ask_place by ref, across stops when unsure which stop they mean (the card groups them by stop), even when a recorded expense seems to match; the pick comes back as the next message. Do not list them in text. To only answer where the user went, answer in text without ask_place.',
};
type Off = { status: 'off' | 'failed'; note: string };
const unavailable = (status: 'off' | 'failed'): Off => ({ status, note: notes[status] });

// Device replies are untrusted; keep bounded fields only.
const bad = (): never => { throw new StoreError('invalidMessage'); };
const object = (value: unknown): Record<string, unknown> => value != null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : bad();
const number = (value: unknown, min: number, max: number): number => typeof value === 'number' && Number.isFinite(value) && value >= min && value <= max ? value : bad();
const string = (value: unknown, max: number): string => typeof value === 'string' && value.trim().length > 0 && value.length <= max ? value : bad();
const list = (value: unknown, max: number): unknown[] => Array.isArray(value) && value.length <= max ? value : bad();
const time = (raw: Record<string, unknown>, from: string, to: string) => {
  const start = number(raw[from], 0, 8.64e15), end = number(raw[to], 0, 8.64e15);
  return end < start ? bad() : { start, end };
};
const latitude = (value: unknown) => number(value, -90, 90), longitude = (value: unknown) => number(value, -180, 180);

function parse(key: string, args: Record<string, unknown>, timeZone: string): number {
  const raw = args[key];
  const ms = typeof raw === 'string' ? parseExpenseDate(raw, timeZone) : null;
  if (ms == null) throw new ToolRejection(`${key} must be a local time like 2026-12-25T12:00.`);
  return ms;
}

function span(args: Record<string, unknown>, timeZone: string): { fromMs: number; toMs: number } {
  const fromMs = parse('from', args, timeZone), toMs = parse('to', args, timeZone);
  if (toMs <= fromMs) throw new ToolRejection('to must be after from.');
  return { fromMs, toMs };
}

// Local wall time to the second, the form from and to take. The zone offset is looked up once per hour, not once per point.
function localClock(timeZone: string): (ms: number) => string {
  const offsets = new Map<number, number>();
  return ms => {
    const hour = Math.floor(ms / 3_600_000);
    let offset = offsets.get(hour);
    if (offset === undefined) {
      const iso = formatISO8601(hour * 3_600_000, timeZone);
      offset = iso.endsWith('Z') ? 0 : (iso.at(-6) === '-' ? -1 : 1) * (Number(iso.slice(-5, -3)) * 60 + Number(iso.slice(-2))) * 60_000;
      offsets.set(hour, offset);
    }
    return new Date(Math.floor(ms / 1000) * 1000 + offset).toISOString().slice(0, 19);
  };
}

const round = (value: number, digits: number) => Math.round(value * 10 ** digits) / 10 ** digits;

export function parseTrack(input: unknown, timeZone: string) {
  const value = object(input);
  if (value.status === 'off' || value.status === 'failed') return unavailable(value.status);
  if (value.status === 'too_many') {
    throw new ToolRejection(`More than ${MAX_POINTS} points in this range. Read it in shorter ranges and combine the results in the script.`);
  }
  if (value.status !== 'ok') return bad();
  const clock = localClock(timeZone);
  const points = list(value.points, MAX_POINTS).map(raw => {
    const point = object(raw);
    const ms = number(point.t, 0, 8.64e15);
    return { time: clock(ms), ms, latitude: round(latitude(point.latitude), 6), longitude: round(longitude(point.longitude), 6),
      accuracy_m: Math.round(number(point.accuracy, -1, 1e7)) };
  }).sort((a, b) => a.ms - b.ms);
  const visits = list(value.visits ?? [], MAX_VISITS).map(raw => {
    const visit = object(raw);
    const { start, end } = time(visit, 'start', 'end');
    return { from: clock(start), to: clock(end), latitude: round(latitude(visit.latitude), 6), longitude: round(longitude(visit.longitude), 6) };
  });
  return { time_zone: timeZone, points, visits };
}

export const readFootprintTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'read_footprint',
    execution: 'client',
    label: 'Check your footprint',
    description: 'Where the user was in a past time range: footprint points from this phone, oldest first, and system-detected visits.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['from', 'to'],
      properties: {
        from: { type: 'string', description: 'Local time yyyy-MM-ddTHH:mm.' },
        to: { type: 'string', description: 'Local time, at most 31 days after from.' },
      },
    },
    instructions: `Read it first for a place they were at but didn't name ("the place I just ate at", "yesterday's café", "where did I go"); for now, use search_nearby_places. "Just now" is the last few hours.
Find stops in the script. The phone records only while moving: consecutive points under 150 m apart with a gap between mean a stay for the gap; points within 150 m over 5+ minutes are a stop; visits are stops. Centre a stop on its own points, not the walk in/out. Skip accuracy_m over 200. Return stops, never raw points; name them with footprint_places.
To record there, end with ask_place on its refs, even if a recorded expense matches. Not for backfilling.`,
  },
  validate: (args, context) => {
    const { fromMs, toMs } = span(args as Record<string, unknown>, context.env.timeZone);
    if (toMs - fromMs > MAX_WINDOW_MS) throw new ToolRejection('Read at most 31 days at a time.');
  },
  run: async (args, context) => {
    if (!context.host.recallFootprint) return { error: 'The footprint is not available here. Ask the user in text where it was.' };
    const request: FootprintRequest = { need: 'track', ...span(inputObject(args, ['from', 'to']), context.env.timeZone) };
    let reply: unknown;
    try { reply = await context.host.recallFootprint(request, context.toolCallId, context.signal); } catch (error) {
      if (context.signal.aborted) throw error;
      return { text: JSON.stringify(unavailable('failed')) };
    }
    return readResult(() => {
      try { return parseTrack(reply, context.env.timeZone); } catch (error) {
        if (error instanceof ToolRejection) invalid(error.message);
        if (error instanceof StoreError) return unavailable('failed');
        throw error;
      }
    }, MAX_SCRIPT_RESULT_BYTES);
  },
};

interface FoundPlace { placeId: string; name: string; address?: string; latitude: number; longitude: number }
interface FoundStop { start: number; end: number; latitude: number; longitude: number; area?: string; places: FoundPlace[] }
export type PlacesReply = { status: 'ok'; stays: FoundStop[] } | { status: 'off' | 'failed' };

export function parsePlaces(input: unknown): PlacesReply {
  const value = object(input);
  if (value.status === 'off' || value.status === 'failed') return { status: value.status };
  if (value.status !== 'ok') return bad();
  return {
    status: 'ok',
    stays: list(value.stays, MAX_SPOTS).map(raw => {
      const stay = object(raw);
      return {
        ...time(stay, 'start', 'end'), latitude: latitude(stay.latitude), longitude: longitude(stay.longitude),
        area: stay.area == null ? undefined : string(stay.area, 200),
        places: (stay.places == null ? [] : list(stay.places, MAX_PLACES)).map(item => {
          const place = object(item);
          return { placeId: string(place.placeId, 300), name: string(place.name, 200), address: place.address == null ? undefined : string(place.address, 500),
            latitude: latitude(place.latitude), longitude: longitude(place.longitude) };
        }),
      };
    }),
  };
}

export function placesResult(stops: FoundStop[], timeZone: string, firstRef = 1): { text: string; stays: TurnStay[]; places: TurnPlace[] } {
  let next = firstRef;
  const places: TurnPlace[] = [];
  const stays: TurnStay[] = stops.map(stop => {
    const nearby = stop.places.map(place => ({ ...place, distanceM: Math.round(distanceM(stop, place)) })).sort((a, b) => a.distanceM - b.distanceM);
    const refs = nearby.map(place => {
      const ref = next++;
      places.push({ ref, ...place });
      return ref;
    });
    return { start: stop.start, end: stop.end, area: stop.area, refs };
  });
  const clock = (ms: number) => localTime(ms, timeZone).replace(/ [+-]\d\d:\d\d$/, '');
  const text = JSON.stringify({
    source: 'Nearby places from Apple Maps',
    stops: stays.map((stay, index) => ({
      stop: index + 1, from: clock(stay.start), to: clock(stay.end).slice(-5), minutes: Math.round((stay.end - stay.start) / 60_000), area: stay.area,
      places: stay.refs.map(ref => {
        const place = places.find(item => item.ref === ref)!;
        return { ref, name: place.name, distance_m: place.distanceM };
      }),
    })),
    note: notes.lookup,
  });
  return { text, stays, places };
}

function spots(args: unknown, timeZone: string): FootprintSpot[] {
  const input = args != null && typeof args === 'object' && !Array.isArray(args) ? args as Record<string, unknown> : {};
  const raw = input.spots;
  if (!Array.isArray(raw) || raw.length < 1 || raw.length > MAX_SPOTS) throw new ToolRejection(`spots must list 1 to ${MAX_SPOTS} stops.`);
  return raw.map(item => {
    const spot = item != null && typeof item === 'object' && !Array.isArray(item) ? item as Record<string, unknown> : {};
    const coordinate = (key: 'latitude' | 'longitude', limit: number) => {
      const value = spot[key];
      if (typeof value !== 'number' || !Number.isFinite(value) || Math.abs(value) > limit) throw new ToolRejection(`Each stop needs a ${key} from read_footprint.`);
      return value;
    };
    return { ...span(spot, timeZone), latitude: coordinate('latitude', 90), longitude: coordinate('longitude', 180) };
  });
}

// Where propose_backfill is offered, the notes name it: with "Not for backfilling" alone, "fill in what I didn't record from my
// footprint" went to ask_place (agent-missing-cases 17 en, footprint-track-v7). Read-only chats lack it, so they keep the plain line.
export const readFootprintWithBackfillTool: SceneTool = {
  ...readFootprintTool,
  definition: { ...readFootprintTool.definition,
    instructions: readFootprintTool.definition.instructions!.replace('Not for backfilling.', 'Backfilling: propose_backfill.') },
};

export const footprintPlacesTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'footprint_places',
    execution: 'client',
    label: 'Check your footprint',
    description: 'Area and Apple Maps places within 150 m of each stop, with ask_place refs.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['spots'],
      properties: {
        spots: {
          type: 'array', minItems: 1, maxItems: MAX_SPOTS, description: 'Likeliest or newest first.',
          items: {
            type: 'object', additionalProperties: false, required: ['from', 'to', 'latitude', 'longitude'],
            properties: {
              from: { type: 'string' },
              to: { type: 'string' },
              latitude: { type: 'number' },
              longitude: { type: 'number' },
            },
          },
        },
      },
    },
  },
  validate: (args, context) => { spots(args, context.env.timeZone); },
  run: async (args, context) => {
    let request: FootprintRequest;
    try { request = { need: 'places', spots: spots(args, context.env.timeZone) }; } catch (error) {
      if (error instanceof ToolRejection) return { error: error.message };
      throw error;
    }
    if (!context.host.recallFootprint) return { error: 'The footprint is not available here. Ask the user in text where it was.' };
    let response: PlacesReply;
    try { response = parsePlaces(await context.host.recallFootprint(request, context.toolCallId, context.signal)); } catch (error) {
      if (context.signal.aborted) throw error;
      response = { status: 'failed' };
    }
    if (response.status !== 'ok') return { text: JSON.stringify(unavailable(response.status)) };
    const { stays } = response;
    const result = numberCard(context.turn, first => placesResult(stays, context.env.timeZone, first), shown => shown.places.map(place => place.ref));
    if (result.places.length > 0) {
      context.turn.nearby = { backend: 'mapkit', places: result.places, stays: result.stays };
      keepTurnPlaces(context.turn, result.places.map(place => ({ ref: place.ref, provider: 'apple' as const, placeId: place.placeId, name: place.name,
        address: place.address, latitude: place.latitude, longitude: place.longitude })));
    }
    return { text: result.text };
  },
};
