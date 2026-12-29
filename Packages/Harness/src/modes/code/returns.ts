// Return-value schemas for the functions a code-mode script calls, by function name. They describe the JSON each tool's result
// carries, so the script declarations can say what comes back. test/returns.test.ts checks them against real results.

export type ReturnSchema = Record<string, unknown>;

export const object = (properties: Record<string, ReturnSchema>, optional: string[] = []): ReturnSchema =>
  ({ type: 'object', properties, required: Object.keys(properties).filter(key => !optional.includes(key)) });
export const nullable = (schema: ReturnSchema): ReturnSchema => ({ ...schema, type: [schema.type as string, 'null'] });
export const array = (items: ReturnSchema): ReturnSchema => ({ type: 'array', items });
export const string: ReturnSchema = { type: 'string' };
export const number: ReturnSchema = { type: 'number' };
export const boolean: ReturnSchema = { type: 'boolean' };
const literal = (...values: string[]): ReturnSchema => ({ type: 'string', enum: values });
/** An object whose keys are not spelled out, such as an echo of the arguments. */
export const record: ReturnSchema = { type: 'object', properties: {}, additionalProperties: true };

export const money = object({ amount: string, currency: string });

/** What every proposal function (propose_*) returns: the card is pending until the user confirms it. */
export const PROPOSAL_RETURNS = object({ proposalId: string, status: literal('pending_confirmation') });

const shown = object({ status: string, note: string });

// Built in Swift (LedgerKit HarnessHistory.swift); keep the two in step.
const historyMessage = (extra: Record<string, ReturnSchema>) => object({
  message_id: string, sent_at: string, role: literal('user', 'assistant'), source: literal('text', 'card'),
  text: string, truncated: boolean, attachments: object({ images_present: boolean, searchable_text: boolean }), current_card_state: string, ...extra,
}, ['attachments', 'current_card_state']);

const nearby = {
  oneOf: [
    object({ status: literal('pro_required', 'quota_exceeded', 'unavailable', 'failed'), remaining: number, resets_at: string, note: string },
      ['remaining', 'resets_at']),
    object({
      source: literal('Apple Maps', 'Google Maps'), fetched_at: string, radius_m: number, distance_kind: string,
      summary: string, note: string,
      places: array(object({ ref: number, name: string, address: nullable(string), distance_m: number, rating: nullable(number),
        review_count: nullable(number), open_now: nullable(boolean), within_radius: boolean }, ['address', 'rating', 'review_count', 'open_now'])),
      eligible: array(number),
    }, ['summary', 'note']),
  ],
};

const footprintStatus = object({ status: literal('off', 'failed'), note: string });
const stayTimes = { stay: number, from: string, to: string, minutes: number, area: string };
const readFootprint = {
  oneOf: [
    footprintStatus,
    object({
      time_zone: string,
      points: array(object({ time: string, ms: number, latitude: number, longitude: number, accuracy_m: number })),
      visits: array(object({ from: string, to: string, latitude: number, longitude: number })),
    }),
  ],
};
const footprintPlaces = {
  oneOf: [
    footprintStatus,
    object({
      source: string,
      stops: array(object({ stop: number, from: string, to: string, minutes: number, area: string, places: array(object({ ref: number, name: string, distance_m: number })) }, ['area'])),
      note: string,
    }),
  ],
};
const backfill = {
  oneOf: [
    footprintStatus,
    object({ status: literal('nothing_missing'), recorded: number, note: string }),
    object({ source: string, stays: array(object({ ...stayTimes, likely: string }, ['area', 'likely'])), already_recorded: number, note: string }),
  ],
};

export const participant = object({ id: string, name: nullable(string) });
const amount = object({ participant, money });
const expense = object({
  id: string, version: nullable(string), merchant: string, category_id: nullable(string), occurred_at: string, ends_at: nullable(string), note: nullable(string),
  total: money, original: nullable(money), payments: array(amount), shares: array(object({ participant, money, reimbursed: money }, ['reimbursed'])),
  lines: array(object({
    id: string, kind: string, name: nullable(string), quantity: string, subtotal: money, split_rule: string,
    consumers: array(object({ participant, weight: string, exact: nullable(money) })), shares: array(amount), refunded_on: string,
  }, ['name', 'refunded_on'])),
  place: nullable(object({ id: string, name: nullable(string), branch: nullable(string), address: nullable(string) }, ['name', 'branch', 'address'])),
  plan: nullable(object({ id: string, title: nullable(string) }, ['title'])),
}, ['version', 'note']);

export const RETURNS: Record<string, ReturnSchema> = {
  run: object({ proposalId: string, status: string, result: record }, ['result']),
  read_expenses: object({ time_zone: string, expenses: array(object({ ...(expense.properties as Record<string, ReturnSchema>), local_date: string }, ['version', 'note'])) }),
  search_chat_history: object({ matches: array(historyMessage({})), has_more: boolean, coverage: record, next_cursor: nullable(string) }),
  read_chat_history: object({ messages: array(historyMessage({ offset: number })), coverage: record, previous_cursor: nullable(string), next_cursor: nullable(string) }),
  get_current_location: { ...string, description: 'A text description of the location and nearby food places.' },
  search_nearby_places: nearby,
  read_footprint: readFootprint,
  footprint_places: footprintPlaces,
  propose_backfill: backfill,
  ask_place: shown,
  ask_date: shown,
  ask_people: shown,
  app_guide: object({ screens: array(record), settings: array(record), operations: array(record) }),
};
