import type { ToolDefinition } from './types.ts';
import { text, names } from './schema.ts';

export const ledgerSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['name', 'currency', 'members'],
  properties: {
    cover: {
      type: 'string',
      enum: ['snow', 'camping', 'island', 'hotpot', 'cake', 'beer', 'apartment', 'couple', 'family', 'football', 'hongbao', 'cart', 'fuji', 'city', 'suitcase', 'notebook'],
      description: 'Cover that best fits the theme: fuji Japan; city sightseeing; island beach; snow skiing; camping hiking; suitcase other travel; hotpot dinners; cake birthday; beer parties; apartment roommates; couple; family; football sports team; hongbao gifts; cart group buying; notebook other.',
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

const ledgerInstructions = `Use for a new trip or gathering. It creates a pending card; after the card appears, never say the ledger is created. members lists companions only, never the user. When <home> says the user's name is unknown, ask how to address them first and put the answer in myName. For a trip, set timeZone from the destination. Fill stays only when the user said which nights they stay where; never invent stays.`;

export const proposeLedgerDefinition: ToolDefinition = {
  name: 'propose_ledger',
  label: "新旅行卡片",
  description: 'Create a pending card for a new trip or gathering ledger.',
  parameters: proposeLedgerSchema,
  instructions: ledgerInstructions,
};
