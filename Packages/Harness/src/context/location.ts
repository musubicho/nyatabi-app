import { StoreError } from '../errors.ts';
import type { Contribution } from '../ports.ts';
import type { Middleware } from './pipeline.ts';
import { attr } from './tags.ts';

export interface NearbyPlace {
  name: string;
  address?: string;
  category?: string;
  latitude: number;
  longitude: number;
  distanceM: number;
  url?: string;
}

export interface UserLocation {
  status: 'available' | 'removed' | 'unavailable' | 'denied';
  latitude?: number;
  longitude?: number;
  accuracyM?: number;
  capturedAt?: number;
  nearbyPlaces?: NearbyPlace[];
  radiusM?: number;
  fetchedAt?: number;
}

// Client frames and tool replies are both untrusted; keep only the bounded fields the model needs.
export function parseUserLocation(input: unknown): UserLocation {
  const bad = (): never => { throw new StoreError('invalidMessage'); };
  const object = (value: unknown): Record<string, unknown> => value != null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : bad();
  const number = (value: unknown, min: number, max: number): number => typeof value === 'number' && Number.isFinite(value) && value >= min && value <= max ? value : bad();
  const string = (value: unknown, max: number): string => typeof value === 'string' && value.trim().length > 0 && value.length <= max ? value : bad();
  const value = object(input);
  const status = value.status;
  if (status === 'removed' || status === 'unavailable' || status === 'denied') return { status };
  if (status !== 'available') return bad();
  const result: UserLocation = {
    status, latitude: number(value.latitude, -90, 90), longitude: number(value.longitude, -180, 180),
    accuracyM: number(value.accuracyM, 0, 100_000), capturedAt: number(value.capturedAt, 0, 8.64e15),
  };
  if (value.nearbyPlaces != null) {
    if (!Array.isArray(value.nearbyPlaces) || value.nearbyPlaces.length > 10) return bad();
    result.radiusM = number(value.radiusM, 1, 10_000);
    result.fetchedAt = number(value.fetchedAt, 0, 8.64e15);
    result.nearbyPlaces = value.nearbyPlaces.map(raw => {
      const place = object(raw);
      const url = place.url == null ? undefined : string(place.url, 2000);
      if (url && !/^https?:\/\//i.test(url)) return bad();
      return {
        name: string(place.name, 200), address: place.address == null ? undefined : string(place.address, 500),
        category: place.category == null ? undefined : string(place.category, 100),
        latitude: number(place.latitude, -90, 90), longitude: number(place.longitude, -180, 180),
        distanceM: number(place.distanceM, 0, result.radiusM!), url,
      };
    });
  }
  return result;
}

const fresh = (at: number | undefined, now: number) => at != null && now - at <= 300_000 && at - now <= 60_000;

export function freshPosition(location: UserLocation, now: number): { latitude: number; longitude: number; accuracyM: number; capturedAt: number } | null {
  if (location.status !== 'available' || !fresh(location.capturedAt, now)) return null;
  return { latitude: location.latitude!, longitude: location.longitude!, accuracyM: location.accuracyM!, capturedAt: location.capturedAt! };
}
const attrs = (values: Record<string, string | number | undefined>) => Object.entries(values)
  .filter(([, value]) => value !== undefined).map(([key, value]) => ` ${key}="${attr(String(value))}"`).join('');

export function locationText(location: UserLocation, now: number, once = false): string {
  const scope = once ? 'current_turn' : undefined;
  if (location.status !== 'available' || !fresh(location.capturedAt, now)) {
    const status = location.status === 'available' ? 'unavailable' : location.status;
    return `<user_location${attrs({ status, scope })}/>\n<nearby_places${attrs({ scope })}/>`;
  }
  const user = `<user_location${attrs({ status: 'available', scope, latitude: location.latitude, longitude: location.longitude,
    accuracy_m: location.accuracyM, captured_at: new Date(location.capturedAt!).toISOString() })}/>`;
  if (!location.nearbyPlaces || !fresh(location.fetchedAt, now)) return `${user}\n<nearby_places${attrs({ status: 'unavailable', scope })}/>`;
  const places = location.nearbyPlaces.map(p => `<place${attrs({ name: p.name, address: p.address, category: p.category,
    latitude: p.latitude, longitude: p.longitude, distance_m: p.distanceM, url: p.url })}/>`).join('\n');
  return `${user}\n<nearby_places${attrs({ scope, radius_m: location.radiusM, fetched_at: new Date(location.fetchedAt!).toISOString() })}>\n${places}\n</nearby_places>`;
}

export function locationMiddleware(input: UserLocation | undefined, now: number, runId: string): Middleware {
  return {
    id: 'location',
    async collect(context) {
      const previous = context.previousContributions.findLast(c => c.source === 'user-location');
      const location = input ? parseUserLocation(input) : { status: 'removed' } as const;
      if (location.status === 'removed' && !previous) return [];
      const text = locationText(location, now);
      if (previous?.content[0]?.type === 'text' && previous.content[0].text === text) return [];
      const item: Contribution = { id: runId, source: 'user-location', kind: 'systemReminder', placement: 'beforeCurrentUserMessage', content: [{ type: 'text', text }] };
      return [item];
    },
  };
}
