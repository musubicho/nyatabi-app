import { distanceM } from '../../../tools/nearby.ts';
import { type Json, malformed, object } from '../../../tools/support/parse.ts';
import type { SceneTool, ToolContext } from '../../../tools/support/sceneTool.ts';

export const FIND_BACKUP_PLACES = 'find_backup_places';
const MAX_PLACES = 5;

const placeNote = 'Offer one or two of these as backups with propose_plan_changes add_alternative on that plan: title = the place name, place = its name and address exactly as given here, with the city or district as area.';

type ApplePlace = { name: string; address: string; latitude: number; longitude: number };

function applePlaces(value: unknown): { status: string; places: ApplePlace[] } {
  const response = object(value);
  const places = (Array.isArray(response.places) ? response.places : []).flatMap((entry): ApplePlace[] => {
    const place = object(entry);
    const { name, address, latitude, longitude } = place;
    if (typeof name !== 'string' || typeof latitude !== 'number' || typeof longitude !== 'number') return [];
    return [{ name, address: typeof address === 'string' ? address : '', latitude, longitude }];
  });
  return { status: typeof response.status === 'string' ? response.status : 'unavailable', places };
}

async function findBackupPlaces(args: Json, context: ToolContext) {
  if (context.turn.nearbySearched) return { error: 'Only one place search per message. Use the places you already found.' };
  const title = typeof args.plan === 'string' && args.plan.trim() ? args.plan.trim() : malformed();
  const query = typeof args.query === 'string' && args.query.trim() ? args.query.trim() : malformed();
  const facts = context.ledgerId ? await context.reader.ledgerFacts(context.ledgerId) : null;
  const plan = facts?.plans.find(row => row.deletedAt == null && String(row.title).trim().toLowerCase() === title.toLowerCase());
  if (!plan) return { error: `No plan is called "${title}". Use the plan title exactly as the itinerary shows it.` };
  const place = plan.placeId == null ? undefined : facts!.places.find(row => String(row.id) === String(plan.placeId) && row.deletedAt == null);
  const latitude = Number(place?.latitude);
  const longitude = Number(place?.longitude);
  if (!place || !Number.isFinite(latitude) || !Number.isFinite(longitude)) {
    return { error: `"${title}" has no place to search around. Ask which area, or suggest a backup without a place.` };
  }
  if (!context.host.searchApplePlaces) return { error: 'Place search is not available here. Suggest a backup without a place.' };
  context.turn.nearbySearched = true;
  let response;
  try {
    response = applePlaces(await context.host.searchApplePlaces({ query, latitude, longitude, language: context.env.locale }, context.toolCallId, context.signal));
  } catch (error) {
    if (context.signal.aborted) throw error;
    return { error: 'The place search failed. Suggest a backup without a place.' };
  }
  if (response.status !== 'ok' || !response.places.length) return { text: JSON.stringify({ source: 'Apple Maps', places: [], note: 'Nothing found. Suggest a backup without a place.' }) };
  const places = response.places.slice(0, MAX_PLACES)
    .map(found => ({ name: found.name, address: found.address, distance_m: Math.round(distanceM({ latitude, longitude }, found)) }));
  return { text: JSON.stringify({ source: 'Apple Maps', places, note: placeNote }) };
}

export const findBackupPlacesTool: SceneTool = {
  readOnly: true,
  definition: {
    name: FIND_BACKUP_PLACES,
    execution: 'either',
    label: 'Find backup places',
    description: 'Search Apple Maps for places near one of the plans, to offer as its backup.',
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['plan', 'query'],
      properties: {
        plan: { type: 'string', minLength: 1, maxLength: 200, description: 'The plan title as the itinerary shows it.' },
        query: { type: 'string', minLength: 1, maxLength: 200, description: 'What to look for, e.g. "aquarium", "museum", "indoor market".' },
      },
    },
    instructions: 'Use when asked to find a backup for a plan, such as an indoor one for rain. One search per message.',
  },
  run: (args, context) => findBackupPlaces(object(args), context),
};
