import type { ToolDefinition } from '../support/types.ts';
import { text, names } from '../support/schema.ts';

export const ledgerSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['name', 'currency', 'members'],
  properties: {
    cover: {
      type: 'string',
      enum: ['snow', 'camping', 'island', 'onsen', 'sakura', 'torii', 'themepark', 'car', 'train', 'hotpot', 'ramen', 'cafe', 'cake', 'beer', 'concert', 'wedding', 'apartment', 'couple', 'family', 'baby', 'pet', 'study', 'football', 'hongbao', 'cart', 'fuji', 'city', 'suitcase', 'notebook'],
      description: 'Cover that best fits the theme: fuji Japan; torii temples and shrines; sakura cherry blossoms; onsen hot springs; themepark theme parks; city sightseeing; island beach; snow skiing; camping hiking; car road trip; train rail trip; suitcase other travel; hotpot dinners; ramen Japanese food; cafe cafés; cake birthday; beer parties; concert concerts and festivals; wedding; apartment roommates; couple; family; baby; pet; study school and courses; football sports team; hongbao gifts; cart group buying; notebook other.',
    },
    currency: text('ISO 4217 currency expenses are recorded in, e.g. JPY.'),
    endsOn: text('End date yyyy-MM-dd.'),
    members: names('Companions, not including the user.'),
    myName: text("The user's own name, only when <home> says it is unknown."),
    name: text('Ledger name, e.g. "冲绳 2026.10".'),
    note: text('One line: where, how, where to stay; used later when recording.'),
    settlementCurrency: text('ISO 4217 currency to settle in; omit when it equals currency.'),
    startsOn: text('Start date yyyy-MM-dd.'),
  },
};

export const proposeLedgerSchema = {
  ...ledgerSchema,
  properties: {
    ...ledgerSchema.properties,
    timeZone: text('IANA time zone of the destination, e.g. Asia/Tokyo.'),
    stays: {
      type: 'array',
      description: 'Where the user stays which nights; needs startsOn and endsOn.',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['area', 'checkIn', 'checkOut'],
        properties: {
          area: text('Area, e.g. "那霸", "恩纳".'),
          checkIn: text('Check-in date yyyy-MM-dd.'),
          checkOut: text('Check-out date yyyy-MM-dd.'),
        },
      },
    },
  },
};

const ledgerInstructions = `Use for a new trip or gathering. When <home> says the user's name is unknown, ask how to address them and set myName. For trips, infer timeZone from the destination and include stays only when the user supplied nights and areas.`;

export const proposeLedgerDefinition: ToolDefinition = {
  name: 'propose_ledger',
  execution: 'either',
  label: "新旅行卡片",
  description: 'Create a pending card for a new trip or gathering ledger.',
  parameters: proposeLedgerSchema,
  instructions: ledgerInstructions,
};
