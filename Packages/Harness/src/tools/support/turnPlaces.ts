import { fail } from './parse.ts';
import type { TurnState } from './sceneTool.ts';

// A place the phone handed the model, which a proposal can attach by ref. Refs are unique in a conversation, in two ranges:
// places on cards the user sees (search and footprint results, and ask_place cards built from them) count up from 1 across
// the conversation, so the numbers on a card stay small and match what the model cites; places only the model sees
// (<nearby_places>, get_current_location, a map pick) take refs from the message's own base, n × 1000 for user message n.
// Google places keep only their id and the centre of the search that found them: the terms allow storing nothing else.
export interface AttachablePlace {
  ref: number;
  provider: 'apple' | 'google';
  placeId?: string;
  name?: string;
  address?: string;
  latitude?: number;
  longitude?: number;
  near?: { latitude: number; longitude: number };
}

// From the app: this message's ref base, and the places on recent nearby-result and ask_place cards, with the refs they were shown with.
export interface PlaceRefs {
  base: number;
  // The next card ref: one past the highest on the conversation's earlier cards.
  card?: number;
  earlier?: AttachablePlace[];
}

// A message's refs run from base + 1 to base + REF_SPAN; card refs stay below it.
export const REF_SPAN = 999;

// Numbers a result's places with card refs, starting over from 1 when the range runs out, and moves the count on.
export function numberCard<T>(turn: TurnState, build: (first: number) => T, refsOf: (result: T) => number[]): T {
  let result = build(turn.nextCardRef ?? 1);
  if (Math.max(0, ...refsOf(result)) > REF_SPAN) result = build(1);
  const refs = refsOf(result);
  if (refs.length > 0) turn.nextCardRef = Math.max(...refs) + 1;
  return result;
}

export type ResolvedPlace =
  | { provider: 'apple'; placeId?: string; name: string; address?: string; latitude: number; longitude: number }
  | { provider: 'google'; placeId: string; near: { latitude: number; longitude: number } };

const finite = (value: unknown, limit: number): value is number => typeof value === 'number' && Number.isFinite(value) && Math.abs(value) <= limit;
const text = (value: unknown, limit: number) => typeof value === 'string' && value.trim().length > 0 && value.length <= limit;

function resolved(place: AttachablePlace): ResolvedPlace | null {
  if (place.placeId != null && !text(place.placeId, 256)) return null;
  if (place.provider === 'google') {
    return place.placeId && place.near && finite(place.near.latitude, 90) && finite(place.near.longitude, 180)
      ? { provider: 'google', placeId: place.placeId, near: { latitude: place.near.latitude, longitude: place.near.longitude } } : null;
  }
  if (!text(place.name, 256) || !finite(place.latitude, 90) || !finite(place.longitude, 180)) return null;
  if (place.address != null && !text(place.address, 2048)) return null;
  return { provider: 'apple', placeId: place.placeId, name: place.name!, address: place.address, latitude: place.latitude!, longitude: place.longitude! };
}

// The message starts with the places on earlier cards; anything the app cannot attach is left out.
export function startTurnPlaces(refs: PlaceRefs | undefined): Pick<TurnState, 'places' | 'nextRef' | 'nextCardRef'> {
  const base = refs && Number.isSafeInteger(refs.base) && refs.base >= 0 ? refs.base : 0;
  // A place picked on the full map arrives already numbered at the start of this message's range.
  const places = (Array.isArray(refs?.earlier) ? refs.earlier : [])
    .filter(place => place && Number.isSafeInteger(place.ref) && place.ref > 0 && place.ref <= base + REF_SPAN && resolved(place) != null);
  const card = refs && Number.isSafeInteger(refs.card) && refs.card! >= 1 && refs.card! <= REF_SPAN ? refs.card! : 1;
  return { places, nextRef: Math.max(base + 1, ...places.filter(place => place.ref > base).map(place => place.ref + 1)), nextCardRef: card };
}

// Numbers places new in this message and adds them to its list; returns their refs.
export function addTurnPlaces(turn: TurnState, places: Omit<AttachablePlace, 'ref'>[]): number[] {
  const start = turn.nextRef ?? 1;
  const limit = start - ((start - 1) % (REF_SPAN + 1)) + REF_SPAN;
  const refs = places.map((_, index) => start + index).filter(ref => ref <= limit);
  turn.places = [...(turn.places ?? []).filter(place => !refs.includes(place.ref)), ...refs.map((ref, index) => ({ ...places[index], ref }))];
  turn.nextRef = start + refs.length;
  return refs;
}

// Places shown again with the refs they already had (an unchanged <nearby_places> from an earlier message).
export function keepTurnPlaces(turn: TurnState, places: AttachablePlace[]): void {
  const refs = new Set(places.map(place => place.ref));
  turn.places = [...(turn.places ?? []).filter(place => !refs.has(place.ref)), ...places];
}

export const PLACE_REF_NOTE = 'When a place has a ref (in <nearby_places>, a search_nearby_places or footprint_places result, or the user\'s pick on your ask_place card), set place.ref and still write its name. Refs stay valid in later messages, and a number the user names from a card is that ref; if the card is refused for its ref, send it again without.';
// Every scene with propose_plans or propose_booking also has propose_expense, which carries the note itself.
export const PLACE_REF_SEE = 'place.ref works as in propose_expense.';
export const placeRefSchema = { type: 'integer', minimum: 1, description: 'Ref of this place where the app showed it, when it has one.' } as const;

// The same schema with place.ref, for the cards that attach places; forms, receipts and expense changes keep the plain one.
export function withPlaceRef<T extends { properties: { place: { properties: object } } }>(schema: T): T {
  const place = schema.properties.place;
  return { ...schema, properties: { ...schema.properties, place: { ...place, properties: { ...place.properties, ref: placeRefSchema } } } };
}

const record = (value: unknown): Record<string, unknown> | null => value != null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : null;

// The card fields that can carry place.ref, as path → ref.
function placeRefs(args: unknown): [string, number][] {
  const root = record(args);
  if (!root) return [];
  const found: [string, number][] = [];
  const take = (path: string, place: unknown) => {
    const ref = record(place)?.ref;
    if (typeof ref === 'number') found.push([path, ref]);
  };
  take('place', root.place);
  take('booking/place', record(root.booking)?.place);
  take('payment/place', record(root.payment)?.place);
  if (Array.isArray(root.plans)) root.plans.forEach((plan, index) => take(`plans/${index}/place`, record(plan)?.place));
  if (Array.isArray(root.changes)) root.changes.forEach((change, index) => take(`changes/${index}/place`, record(change)?.place));
  return found;
}

// The places a card attaches by ref. A recovered call keeps its card and attaches nothing: the list it was shown cannot be rebuilt.
export function resolvePlaceRefs(args: unknown, turn: TurnState | undefined): Record<string, ResolvedPlace> | undefined {
  const refs = placeRefs(args);
  if (!refs.length || turn?.recovering) return undefined;
  const places: Record<string, ResolvedPlace> = {};
  for (const [path, ref] of refs) {
    const place = turn?.places?.find(item => item.ref === ref);
    if (!place) fail(`The app cannot attach place.ref ${ref} here. Use a ref shown in this message's <nearby_places>, a search_nearby_places or footprint_places result, or an ask_place card, or omit ref.`);
    const value = resolved(place!);
    if (value) places[path] = JSON.parse(JSON.stringify(value));
  }
  return Object.keys(places).length ? places : undefined;
}
