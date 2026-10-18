import type { CapsuleStore } from '../../../capsule.ts';
import { freshPosition, parseUserLocation } from '../../../context/location.ts';
import { distanceM, nearbyRequest, parseNearbyResponse } from '../../../tools/nearby.ts';
import { type Json, fail, malformed, object } from '../../../tools/support/parse.ts';
import type { SceneTool, ToolContext } from '../../../tools/support/sceneTool.ts';

export const POLL_LIMITS = { minOptions: 2, maxOptions: 8, minMinutes: 10, maxMinutes: 24 * 60, maxPlaces: 6, enrichPlaces: 3 };
export const FIND_POLL_PLACES = 'find_poll_places';

const placeNote = 'Put the places you pick into propose_poll (or add_poll_places) by placeId. Never write their names, ratings, hours or addresses in your reply; the poll card shows them.';

async function findPollPlaces(args: Json, context: ToolContext) {
  if (context.turn.nearbySearched) return { error: 'Only one place search per message. Use the places you already found.' };
  const query = typeof args.query === 'string' && args.query.trim() ? args.query.trim() : malformed();
  const shared = context.host.requestLocation
    ? await context.host.requestLocation(context.toolCallId, context.signal).then(parseUserLocation).catch(() => null)
    : null;
  const center = shared ? freshPosition(shared, Date.now()) : null;
  if (!center) return { error: 'No shared location from the asker. Ask which area they are in, or make a poll with text options instead.' };
  if (!context.host.searchNearby) return { error: 'Place search is not available here. Make a poll with text options instead.' };
  const request = nearbyRequest({ query, need: 'recommend', openNow: true }, center, context.env.locale);
  context.turn.nearbySearched = true;
  let response;
  try { response = parseNearbyResponse(await context.host.searchNearby(request, context.toolCallId, context.signal)); } catch (error) {
    if (context.signal.aborted) throw error;
    return { error: 'The place search failed. Make a poll with text options instead.' };
  }
  if (response.status !== 'ok') {
    return { text: JSON.stringify({ status: response.status, note: 'Place search is not available for this person. Make a poll with 2 to 4 text options (kinds of food or areas) instead.' }) };
  }
  const found = response.candidates
    .map(candidate => ({ candidate, distance: Math.round(distanceM(request, candidate)) }))
    .filter(({ candidate, distance }) => distance <= request.radiusM && candidate.openNow === true)
    .slice(0, POLL_LIMITS.maxPlaces)
    .map(({ candidate, distance }) => ({ placeId: candidate.placeId, name: candidate.name, distance_m: distance, rating: candidate.rating, open_now: true }));
  return { text: JSON.stringify({ source: 'Google Maps', places: found, note: placeNote }) };
}

export const findPollPlacesTool: SceneTool = {
  readOnly: true,
  definition: {
    name: FIND_POLL_PLACES,
    execution: 'server',
    label: 'Find places for a poll',
    description: 'Find up to 6 places open now within 1 km of the asker, to put into a poll.',
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['query'],
      properties: { query: { type: 'string', minLength: 1, maxLength: 200, description: 'What to look for in English, e.g. "dinner", "ramen", "izakaya".' } },
    },
    instructions: 'Use only to build a poll. One search per message.',
  },
  run: (args, context) => findPollPlaces(object(args), context),
};

function pollOption(value: unknown): Json {
  const option = object(value);
  const text = typeof option.text === 'string' ? option.text.trim() : '';
  const placeId = typeof option.placeId === 'string' ? option.placeId.trim() : '';
  if (Boolean(text) === Boolean(placeId)) fail('Each option needs exactly one of text or placeId');
  if (text.length > 100 || placeId.length > 300) fail('An option is too long');
  return text ? { text } : { placeId };
}

export function validatePoll(args: unknown): Json {
  const poll = object(args);
  const question = typeof poll.question === 'string' ? poll.question.trim() : '';
  if (!question || question.length > 200) fail('The question needs 1 to 200 characters');
  if (typeof poll.multi !== 'boolean') malformed();
  const minutes = poll.closesInMinutes;
  if (typeof minutes !== 'number' || !Number.isInteger(minutes) || minutes < POLL_LIMITS.minMinutes || minutes > POLL_LIMITS.maxMinutes) {
    fail('closesInMinutes must be a whole number from 10 to 1440');
  }
  const options = Array.isArray(poll.options) ? poll.options.map(pollOption) : malformed();
  if (options.length < POLL_LIMITS.minOptions || options.length > POLL_LIMITS.maxOptions) fail('A poll needs 2 to 8 options');
  return { question, multi: poll.multi, closesInMinutes: minutes, options };
}

const optionSchema = {
  type: 'object',
  additionalProperties: false,
  properties: {
    text: { type: 'string', minLength: 1, maxLength: 100, description: 'A short choice, e.g. "Ramen".' },
    placeId: { type: 'string', minLength: 1, maxLength: 300, description: `A placeId from ${FIND_POLL_PLACES}.` },
  },
} as const;

export const proposePollTool: SceneTool = {
  readOnly: false,
  definition: {
    name: 'propose_poll',
    execution: 'server',
    label: 'Poll',
    description: 'Post a poll card the whole group votes on. It is posted right away; nobody confirms it.',
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['question', 'multi', 'closesInMinutes', 'options'],
      properties: {
        question: { type: 'string', minLength: 1, maxLength: 200, description: 'The question in the group\'s language, without place names.' },
        multi: { type: 'boolean', description: 'true lets everyone pick several options. Use false only when the asker asked for a single choice.' },
        closesInMinutes: { type: 'integer', minimum: 10, maximum: 1440, description: 'Minutes until it closes; 30 unless the asker said otherwise.' },
        options: { type: 'array', minItems: 2, maxItems: 8, items: optionSchema, description: 'Each option has text or placeId, never both.' },
      },
    },
    instructions: 'Use 2 to 4 options unless the asker wants more. Do not vote yourself.',
  },
  card: async args => {
    validatePoll(args);
    return { kind: 'poll', targetLedgerId: null };
  },
};

export const addPollPlacesTool: SceneTool = {
  readOnly: false,
  definition: {
    name: 'add_poll_places',
    execution: 'server',
    label: 'Add places to a poll',
    description: 'Add up to 3 places to the poll you were asked to fill. They appear in the poll right away; nobody confirms them.',
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['placeIds'],
      properties: { placeIds: { type: 'array', minItems: 1, maxItems: 3, items: { type: 'string', minLength: 1, maxLength: 300 }, description: `placeIds from ${FIND_POLL_PLACES}.` } },
    },
    instructions: 'Use only when asked to add places to an existing poll.',
  },
  card: async args => {
    const ids = object(args).placeIds;
    if (!Array.isArray(ids) || ids.length < 1 || ids.length > POLL_LIMITS.enrichPlaces || !ids.every(id => typeof id === 'string' && id.trim())) fail('placeIds needs 1 to 3 placeIds');
    return { kind: 'pollPlaces', targetLedgerId: null };
  },
};

export function pollPlacesOf(store: CapsuleStore, runId: string): Array<{ placeId: string; name: string }> {
  return store.transcript.flatMap(entry => {
    const message = entry.message as { role: string; toolName?: string; isError?: boolean; content?: Array<{ type: string; text?: string }> };
    if (entry.runId !== runId || message.role !== 'toolResult' || message.toolName !== FIND_POLL_PLACES || message.isError) return [];
    try {
      const places = (JSON.parse(message.content?.[0]?.text ?? '') as { places?: Array<{ placeId?: unknown; name?: unknown }> }).places ?? [];
      return places.flatMap(place => typeof place.placeId === 'string' && typeof place.name === 'string' ? [{ placeId: place.placeId, name: place.name }] : []);
    } catch {
      return [];
    }
  });
}
