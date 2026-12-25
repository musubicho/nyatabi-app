import { trimSwift } from '../foundation.ts';
import { type Json, object, resolver } from './support/parse.ts';
import { type SceneTool, type ToolContext, ToolRejection } from './support/sceneTool.ts';
import type { ToolDefinition } from './support/types.ts';

// The app draws a card for the scene and sends the user's pick back as their next message.
const shown = JSON.stringify({ status: 'shown',
  note: "The card is now shown under your message. End your reply here: do not list or repeat the options, and wait for the user's next message, which carries their pick." });
const question = { type: 'string', minLength: 1, maxLength: 60, description: 'Short question shown as the card title, in the user\'s language.' };
const reject = (message: string): never => { throw new ToolRejection(message); };

function text(args: Json, key: string, max: number): string {
  const value = typeof args[key] === 'string' ? trimSwift(args[key] as string, 'whitespacesAndNewlines') : '';
  return value && value.length <= max ? value : reject(`${key} must be a non-empty string of at most ${max} characters.`);
}

function list<T>(args: Json, key: string, min: number, max: number, item: (value: unknown) => T): T[] {
  const value = args[key];
  if (!Array.isArray(value) || value.length < min || value.length > max) reject(`${key} needs ${min} to ${max} items.`);
  const items = (value as unknown[]).map(item);
  if (new Set(items.map(entry => JSON.stringify(entry))).size !== items.length) reject(`${key} has duplicates.`);
  return items;
}

// run() errors are not caught by the turn, so a rejection there comes back as an error result.
const guarded = (run: NonNullable<SceneTool['run']>): NonNullable<SceneTool['run']> => async (value, context) => {
  try { return await run(value, context); } catch (error) {
    if (error instanceof ToolRejection) return { error: error.message };
    throw error;
  }
};

const args = (value: unknown): Json => { try { return object(value); } catch { return reject('Arguments must be an object.'); } };

function realDay(value: unknown): string {
  const match = typeof value === 'string' ? /^(\d{4})-(\d{2})-(\d{2})$/.exec(value) : null;
  const date = match ? new Date(Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3]))) : null;
  return match && date && date.getUTCMonth() === Number(match[2]) - 1 && date.getUTCDate() === Number(match[3])
    ? value as string : reject(`Invalid date ${JSON.stringify(value)}; use yyyy-MM-dd.`);
}

export const askPlaceDefinition: ToolDefinition = {
  name: 'ask_place',
  execution: 'client',
  label: '请你选一个地点',
  description: 'Show a map card of places from this message\'s nearby lookup or footprint recall so the user taps the one they mean.',
  parameters: {
    type: 'object', additionalProperties: false, required: ['question', 'refs'],
    properties: {
      question,
      refs: { type: 'array', minItems: 2, maxItems: 5, uniqueItems: true, items: { type: 'integer', minimum: 1 }, description: 'Refs from the latest search_nearby_places or recall_footprint result, closest or likeliest first.' },
    },
  },
  instructions: 'When the user asks to record or confirm where they are, or which nearby place they mean, do not ask in text: call search_nearby_places with need="lookup" (even when nearby_places is already in context), then put 2 to 5 plausible places from that result on this card. Write one short sentence before the call; the card ends your reply. The pick comes back as the user\'s next message, with the place they are at.',
};

export const askPlaceTool: SceneTool = {
  definition: askPlaceDefinition,
  readOnly: true,
  endsTurn: true,
  validate: value => {
    const input = args(value);
    text(input, 'question', 60);
    list(input, 'refs', 2, 5, ref => Number.isInteger(ref) && (ref as number) >= 1 ? ref as number : reject('refs must be positive integers.'));
  },
  run: guarded(async (value, context: ToolContext) => {
    const input = args(value);
    const nearby = context.turn.nearby;
    // One nearby search runs per message, so once a search has run without a usable lookup the card is out of reach.
    if (!nearby && !context.turn.nearbySearched) return { error: 'No place list in this message. Call search_nearby_places with need="lookup" (where the user is now) or recall_footprint with need="lookup" (where they were) first.' };
    if (!nearby || nearby.backend !== 'mapkit') {
      return { error: 'Only places from a need="lookup" search can go on a pick card, and this message already used its one search. Do not search again: ask in text which place they mean.' };
    }
    const refs = input.refs as number[];
    const places = refs.map(ref => nearby.places.find(place => place.ref === ref) ?? reject(`Ref ${ref} is not in the latest search result.`));
    // Footprint places stay under the stay they were found near, in the order the stays came.
    const stays = nearby.stays?.map(stay => ({ start: stay.start, end: stay.end, area: stay.area, refs: stay.refs.filter(ref => refs.includes(ref)) }))
      .filter(stay => stay.refs.length > 0);
    const ordered = stays ? stays.flatMap(stay => stay.refs).map(ref => places.find(place => place.ref === ref)!) : places;
    const card = { scene: 'place', question: text(input, 'question', 60), center: nearby.center, places: ordered, stays };
    return { text: shown, card: JSON.stringify(card) };
  }),
};

export const askDateDefinition: ToolDefinition = {
  name: 'ask_date',
  execution: 'client',
  label: '请你选一天',
  description: 'Show a card of candidate days so the user taps the one they mean.',
  parameters: {
    type: 'object', additionalProperties: false, required: ['question', 'dates'],
    properties: {
      question,
      dates: { type: 'array', minItems: 2, maxItems: 7, uniqueItems: true, items: { type: 'string', description: 'yyyy-MM-dd' }, description: 'Candidate days in the order to show them.' },
    },
  },
  instructions: 'When an expense or plan needs a date the user left ambiguous between a few specific days, offer them on this card instead of asking in text. Do not ask when the date is clear or a sensible default exists. Write one short sentence before the call and stop after it.',
};

export const askDateTool: SceneTool = {
  definition: askDateDefinition,
  readOnly: true,
  endsTurn: true,
  validate: value => {
    const input = args(value);
    text(input, 'question', 60);
    list(input, 'dates', 2, 7, realDay);
  },
  run: guarded(async value => {
    const input = args(value);
    return { text: shown, card: JSON.stringify({ scene: 'date', question: text(input, 'question', 60), dates: list(input, 'dates', 2, 7, realDay) }) };
  }),
};

export const askPeopleDefinition: ToolDefinition = {
  name: 'ask_people',
  execution: 'client',
  label: '请你选人',
  description: 'Show a card of ledger members so the user taps who shares an expense.',
  parameters: {
    type: 'object', additionalProperties: false, required: ['question', 'participants'],
    properties: {
      question,
      participants: { type: 'array', minItems: 2, maxItems: 12, uniqueItems: true, items: { type: 'string' }, description: 'Member names to offer.' },
      preselected: { type: 'array', maxItems: 12, uniqueItems: true, items: { type: 'string' }, description: 'Members to tick by default, a subset of participants.' },
    },
  },
  instructions: 'When you need to know who shares an expense and neither the message nor the context says, offer the members on this card instead of asking in text. Do not ask when the user named them or splitting with everyone is clearly fine. Write one short sentence before the call and stop after it.',
};

export const askPeopleTool: SceneTool = {
  definition: askPeopleDefinition,
  readOnly: true,
  endsTurn: true,
  validate: value => {
    const input = args(value);
    text(input, 'question', 60);
    list(input, 'participants', 2, 12, name => typeof name === 'string' ? name : reject('participants must be names.'));
  },
  run: guarded(async (value, context: ToolContext) => {
    const input = args(value);
    if (!context.ledgerId) return { error: 'This chat has no members to choose from.' };
    const facts = await context.reader.ledgerFacts(context.ledgerId);
    const members = (facts?.participants ?? []).filter(member => member.deletedAt == null);
    const resolve = resolver(members);
    const id = (name: unknown): string => {
      try { return resolve(name as string); } catch (error) { return reject((error as Error).message); }
    };
    const people = list(input, 'participants', 2, 12, name => {
      const key = id(name);
      return { id: key, name: members.find(member => member.id === key)!.name as string };
    });
    const preselected = input.preselected == null ? [] : list(input, 'preselected', 0, 12, id);
    if (preselected.some(key => !people.some(person => person.id === key))) return { error: 'preselected must be a subset of participants.' };
    return { text: shown, card: JSON.stringify({ scene: 'people', question: text(input, 'question', 60), people, preselected }) };
  }),
};
