import type { ToolDefinition } from '../../../tools/support/types.ts';
import { text, names } from '../../../tools/support/schema.ts';
import { trimSwift } from '../../../foundation.ts';
import { isLedgerDay } from '../../../tools/support/dates.ts';
import type { SceneTool } from '../../../tools/support/sceneTool.ts';
import { asString, fail, invalidCurrency, invalidDate, isCurrencyCode, isTimeZone, malformed, object, optionalArray, optionalString, string, validateStays } from '../../../tools/support/parse.ts';

export const COVERS = ['snow', 'camping', 'island', 'onsen', 'sakura', 'torii', 'themepark', 'car', 'train', 'hotpot', 'ramen', 'cafe', 'cake', 'beer', 'concert', 'wedding', 'apartment', 'couple', 'family', 'baby', 'pet', 'study', 'football', 'hongbao', 'cart', 'fuji', 'city', 'suitcase', 'notebook'];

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

export function decodeLedgerProposal(args: unknown) {
  const proposal = object(args);
  const raw = {
    name: string(proposal, 'name'), note: optionalString(proposal, 'note'), members: optionalArray(proposal, 'members', asString) ?? malformed(),
    currency: string(proposal, 'currency'), settlementCurrency: optionalString(proposal, 'settlementCurrency'),
    startsOn: optionalString(proposal, 'startsOn'), endsOn: optionalString(proposal, 'endsOn'),
    myName: optionalString(proposal, 'myName'), cover: optionalString(proposal, 'cover'),
  };
  const name = trimSwift(raw.name, 'whitespacesAndNewlines');
  if (!name) malformed();
  const myName = raw.myName === undefined ? undefined : trimSwift(raw.myName, 'whitespacesAndNewlines') || undefined;
  const cover = raw.cover !== undefined && COVERS.includes(raw.cover) ? raw.cover : undefined;
  const seen = new Set(myName === undefined ? [] : [myName.toLowerCase()]);
  const members = raw.members.map(m => trimSwift(m, 'whitespacesAndNewlines')).filter(m => {
    if (!m || seen.has(m.toLowerCase())) return false;
    seen.add(m.toLowerCase());
    return true;
  });
  for (const value of [raw.currency, ...(raw.settlementCurrency === undefined ? [] : [raw.settlementCurrency])]) {
    if (!isCurrencyCode(value)) invalidCurrency(value);
  }
  for (const date of [raw.startsOn, raw.endsOn]) if (date !== undefined && !isLedgerDay(date)) invalidDate(date);
  if (raw.startsOn !== undefined && raw.endsOn !== undefined && raw.startsOn > raw.endsOn) invalidDate(raw.endsOn);
  const timeZone = optionalString(proposal, 'timeZone');
  if (timeZone !== undefined && !isTimeZone(timeZone)) fail(`时区无效：${timeZone}`);
  const stays = optionalArray(proposal, 'stays', value => {
    const stay = object(value);
    return { area: trimSwift(string(stay, 'area'), 'whitespacesAndNewlines'), checkIn: string(stay, 'checkIn'), checkOut: string(stay, 'checkOut') };
  });
  if (stays?.length) validateStays(stays, raw.startsOn, raw.endsOn);
  return { ...raw, name, myName, cover, members, timeZone, stays };
}

export const proposeLedgerTool: SceneTool = {
  definition: proposeLedgerDefinition,
  readOnly: false,
  async card(args, { scope }) {
    if (scope !== 'home') return malformed();
    decodeLedgerProposal(args);
    return { kind: 'ledgerProposal', targetLedgerId: null };
  },
};
