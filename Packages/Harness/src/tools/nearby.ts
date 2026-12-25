import { freshPosition, parseUserLocation } from '../context/location.ts';
import { keepTurnPlaces, numberCard } from './support/turnPlaces.ts';
import { StoreError } from '../errors.ts';
import { type SceneTool, type ToolContext, ToolRejection, type TurnPlace } from './support/sceneTool.ts';

export type NearbyNeed = 'lookup' | 'recommend';
export type NearbyBackend = 'mapkit' | 'lite' | 'places';

export interface NearbyArguments {
  query: string;
  need: NearbyNeed;
  minRating?: number;
  minReviews?: number;
  openNow?: boolean;
  sortByRating?: boolean;
}

export interface NearbyRequest extends NearbyArguments {
  backend: NearbyBackend;
  latitude: number;
  longitude: number;
  accuracyM: number;
  capturedAt: number;
  radiusM: number;
  languageCode: string;
}

export interface NearbyCandidate {
  ref?: number;
  placeId: string;
  name: string;
  address?: string;
  latitude: number;
  longitude: number;
  rating?: number;
  reviewCount?: number;
  openNow?: boolean;
  url?: string;
}

export interface NearbyPoints {
  charged: number;
  remaining: number;
  resetsAt: number;
}

export type NearbyResponse =
  | { status: 'ok'; backend: NearbyBackend; fetchedAt: number; summary?: string; candidates: NearbyCandidate[]; points?: NearbyPoints }
  | { status: 'pro_required' | 'quota_exceeded' | 'unavailable' | 'failed'; remaining?: number; resetsAt?: number };

export const NEARBY_RADIUS_M = 1000;
const FILTERS = ['minRating', 'minReviews', 'openNow', 'sortByRating'] as const;

export function nearbyBackend(args: NearbyArguments): NearbyBackend {
  const filtered = args.minRating != null || args.minReviews != null || args.openNow === true || args.sortByRating === true;
  if (args.need === 'lookup' && filtered) throw new Error('invalid_arguments: need="lookup" cannot carry rating, review, open-now or sort filters.');
  return args.need === 'lookup' ? 'mapkit' : filtered ? 'places' : 'lite';
}

export function nearbyRequest(args: NearbyArguments, center: { latitude: number; longitude: number; accuracyM: number; capturedAt: number }, languageCode: string): NearbyRequest {
  const request: NearbyRequest = { backend: nearbyBackend(args), query: args.query, need: args.need, ...center, radiusM: NEARBY_RADIUS_M, languageCode };
  for (const key of FILTERS) if (args[key] != null) Object.assign(request, { [key]: args[key] });
  return request;
}

// Device replies are untrusted; keep only bounded fields the model and the card need.
export function parseNearbyResponse(input: unknown): NearbyResponse {
  const bad = (): never => { throw new StoreError('invalidMessage'); };
  const object = (value: unknown): Record<string, unknown> => value != null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : bad();
  const number = (value: unknown, min: number, max: number): number => typeof value === 'number' && Number.isFinite(value) && value >= min && value <= max ? value : bad();
  const string = (value: unknown, max: number): string => typeof value === 'string' && value.trim().length > 0 && value.length <= max ? value : bad();
  const optional = <T>(value: unknown, read: (value: unknown) => T): T | undefined => value == null ? undefined : read(value);
  const value = object(input);
  if (value.status === 'pro_required' || value.status === 'quota_exceeded' || value.status === 'unavailable' || value.status === 'failed') {
    return { status: value.status, remaining: optional(value.remaining, v => number(v, 0, 1_000_000)), resetsAt: optional(value.resetsAt, v => number(v, 0, 8.64e15)) };
  }
  if (value.status !== 'ok') return bad();
  const backend = value.backend === 'mapkit' || value.backend === 'lite' || value.backend === 'places' ? value.backend : bad();
  if (!Array.isArray(value.candidates) || value.candidates.length > 20) return bad();
  const points = optional(value.points, v => {
    const raw = object(v);
    return { charged: number(raw.charged, 0, 1_000_000), remaining: number(raw.remaining, 0, Number.MAX_SAFE_INTEGER), resetsAt: number(raw.resetsAt, 0, 8.64e15) };
  });
  return {
    status: 'ok', backend, fetchedAt: number(value.fetchedAt, 0, 8.64e15), summary: optional(value.summary, v => string(v, 8000)), points,
    candidates: value.candidates.map(raw => {
      const place = object(raw);
      const url = optional(place.url, v => string(v, 2000));
      if (url && !/^https?:\/\//i.test(url)) return bad();
      return {
        ref: optional(place.ref, v => Math.floor(number(v, 1, 100))), placeId: string(place.placeId, 300), name: string(place.name, 200), address: optional(place.address, v => string(v, 500)),
        latitude: number(place.latitude, -90, 90), longitude: number(place.longitude, -180, 180),
        rating: optional(place.rating, v => number(v, 0, 5)), reviewCount: optional(place.reviewCount, v => Math.floor(number(v, 0, 1e9))),
        openNow: optional(place.openNow, v => typeof v === 'boolean' ? v : bad()), url,
      };
    }),
  };
}

export function distanceM(a: { latitude: number; longitude: number }, b: { latitude: number; longitude: number }): number {
  const rad = Math.PI / 180;
  const h = Math.sin((b.latitude - a.latitude) * rad / 2) ** 2
    + Math.cos(a.latitude * rad) * Math.cos(b.latitude * rad) * Math.sin((b.longitude - a.longitude) * rad / 2) ** 2;
  return 6371000 * 2 * Math.asin(Math.sqrt(Math.min(1, h)));
}

// firstRef: where this message's numbering stands, so refs stay unique in the conversation.
export function nearbyResult(request: NearbyRequest, response: NearbyResponse, firstRef = 1): { text: string; card: string } {
  const conditions = Object.fromEntries(FILTERS.filter(key => request[key] != null).map(key => [key, request[key]]));
  if (response.status !== 'ok') {
    const notes = {
      pro_required: 'Filtering by rating, review count, opening status or sorting by rating needs Nyatabi Pro. Tell the user; do not search again with fewer conditions unless they ask.',
      quota_exceeded: 'The enhanced place search allowance is used up for this period. Tell the user; do not search again with fewer conditions unless they ask.',
      unavailable: 'Nearby search is unavailable right now. Do not claim results.',
      failed: 'The search failed. Do not claim that no places exist, and do not retry in this message.',
    };
    const resetsAt = response.resetsAt ? new Date(response.resetsAt).toISOString() : undefined;
    return {
      text: JSON.stringify({ status: response.status, remaining: response.remaining, resets_at: resetsAt, note: notes[response.status] }),
      card: JSON.stringify({ status: response.status, backend: request.backend, query: request.query, remaining: response.remaining, resetsAt: response.resetsAt, conditions }),
    };
  }
  const given = response.candidates.map(candidate => candidate.ref);
  const keepsRefs = given.every(ref => ref != null) && new Set(given).size === given.length;
  const places = response.candidates.map((candidate, index) => {
    const distance = Math.round(distanceM(request, candidate));
    return { candidate, ref: firstRef - 1 + (keepsRefs ? candidate.ref! : index + 1), distance, within: distance <= request.radiusM };
  });
  const passes = ({ candidate, within }: typeof places[number]) => within && (response.backend !== 'places' || (
    (request.minRating == null || (candidate.rating != null && candidate.rating >= request.minRating))
    && (request.minReviews == null || (candidate.reviewCount != null && candidate.reviewCount >= request.minReviews))
    && (!request.openNow || candidate.openNow === true)));
  const eligible = places.filter(passes);
  if (response.backend === 'places' && request.sortByRating) eligible.sort((a, b) => (b.candidate.rating ?? -1) - (a.candidate.rating ?? -1));
  const summary = response.backend === 'lite' ? response.summary?.replace(/\[(\d+)\]/g, (_, n: string) => `[${firstRef + Number(n)}]`) : undefined;
  const refs = eligible.map(place => place.ref);
  return {
    text: JSON.stringify({
      source: response.backend === 'mapkit' ? 'Apple Maps' : 'Google Maps', fetched_at: new Date(response.fetchedAt).toISOString(),
      radius_m: request.radiusM, distance_kind: 'straight-line', summary,
      note: response.backend === 'lite' ? 'The app shows this summary and its sources verbatim under your reply, as Google Maps requires. Do not repeat, rephrase, extend or reorder it, and do not name places, ratings or details from it; write at most one short sentence that introduces it.' : undefined,
      places: places.map(({ candidate, ref, distance, within }) => ({ ref, name: candidate.name, address: candidate.address, distance_m: distance,
        rating: candidate.rating, review_count: candidate.reviewCount, open_now: candidate.openNow, within_radius: within })),
      eligible: refs,
    }),
    card: JSON.stringify({
      status: 'ok', backend: response.backend, query: request.query, fetchedAt: response.fetchedAt, summary, conditions, points: response.points, eligible: refs,
      center: { latitude: request.latitude, longitude: request.longitude },
      places: places.map(({ candidate, ref, distance }) => ({ ref, placeId: candidate.placeId, name: candidate.name, address: candidate.address,
        latitude: candidate.latitude, longitude: candidate.longitude, distanceM: distance, rating: candidate.rating, reviewCount: candidate.reviewCount,
        openNow: candidate.openNow, url: candidate.url })),
    }),
  };
}

async function searchNearby(args: NearbyArguments, context: ToolContext) {
  if (context.turn.nearbySearched) return { error: 'Only one nearby search per user message. Answer from the previous result.' };
  const { locationRequest } = context.turn;
  const shared = locationRequest ? await locationRequest.then(parseUserLocation).catch(() => null) : null;
  const now = Date.now();
  const center = (shared && freshPosition(shared, now)) ?? (context.location ? freshPosition(parseUserLocation(context.location), now) : null);
  if (!center) return { error: 'No fresh location. Call get_current_location first, or ask the user for an area.' };
  if (!context.host.searchNearby) return { error: 'Nearby search is not available on this device.' };
  const nearby = nearbyRequest(args, center, context.env.locale);
  context.turn.nearbySearched = true;
  let response;
  try { response = parseNearbyResponse(await context.host.searchNearby(nearby, context.toolCallId, context.signal)); } catch (error) {
    if (context.signal.aborted) throw error;
    return { error: 'The nearby search failed or returned an invalid result. Do not claim that no places exist.' };
  }
  const result = numberCard(context.turn, first => nearbyResult(nearby, response, first),
    shown => (JSON.parse(shown.card) as { places?: TurnPlace[] }).places?.map(place => place.ref) ?? []);
  if (response.status === 'ok') {
    const card = JSON.parse(result.card) as { places: TurnPlace[]; eligible: number[] };
    // Only places inside the search radius can be where the user is.
    const places = card.places.filter(place => card.eligible.includes(place.ref));
    context.turn.nearby = { backend: response.backend, center: { latitude: nearby.latitude, longitude: nearby.longitude }, places };
    const near = { latitude: nearby.latitude, longitude: nearby.longitude };
    keepTurnPlaces(context.turn, places.map(place => response.backend === 'mapkit'
      ? { ref: place.ref, provider: 'apple' as const, placeId: place.placeId, name: place.name, address: place.address, latitude: place.latitude, longitude: place.longitude }
      : { ref: place.ref, provider: 'google' as const, placeId: place.placeId, near }));
  }
  return result;
}

export const searchNearbyPlacesTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'search_nearby_places',
    execution: 'client',
    label: 'Search nearby places',
    description: "Search places within 1 km (straight line) of the user's current location.",
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['query', 'need'],
      properties: {
        query: { type: 'string', minLength: 1, maxLength: 500, description: 'Local category term in English, plus any cuisine or feature the user named.' },
        need: { type: 'string', enum: ['lookup', 'recommend'], description: 'lookup: names, addresses or distance only, with no filters. recommend: the user wants good, popular or well-rated places, or states any filter below (rating, reviews, open now, sort).' },
        minRating: { type: 'number', minimum: 0, maximum: 5, description: 'Only an explicit rating threshold the user stated.' },
        minReviews: { type: 'integer', minimum: 0, description: 'Only an explicit review-count threshold the user stated.' },
        openNow: { type: 'boolean', description: 'Only when the user explicitly needs places open now.' },
        sortByRating: { type: 'boolean', description: 'Only when the user explicitly asks to rank by rating.' },
      },
    },
    instructions: `Use for places near the user's current location. It needs a fresh <user_location>; without one, call get_current_location first. For a named area or a destination elsewhere, do not use it.
Set minRating, minReviews, openNow or sortByRating only when the user states that condition; never infer them from words like "good" or "tasty". The user's language does not imply a cuisine.
One search per user message. For a result with a Google Maps summary, follow its note: the app shows the summary itself. Otherwise recommend at most 3 places from eligible and cite each as [ref] right after its name. State only ratings, review counts, hours and descriptions the result contains; a Google summary is the provider's claim. If eligible is empty, say this search returned no matching places, not that none exist. For pro_required or quota_exceeded, tell the user plainly and do not search again with looser conditions unless they ask. Results are read-only; add a place to plans only after the user asks.`,
  },
  validate: args => {
    try { nearbyBackend(args as NearbyArguments); } catch (error) { throw new ToolRejection((error as Error).message); }
  },
  run: (args, context) => searchNearby(args as NearbyArguments, context),
};
