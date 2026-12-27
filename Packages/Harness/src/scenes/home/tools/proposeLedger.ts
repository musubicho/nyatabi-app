import type { ToolDefinition } from '../../../tools/support/types.ts';
import { text } from '../../../tools/support/schema.ts';
import type { SceneTool } from '../../../tools/support/sceneTool.ts';
import { decodeLedgerProposal, ledgerSchema } from '../../../tools/support/ledgerSchema.ts';
import { malformed } from '../../../tools/support/parse.ts';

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

export const proposeLedgerTool: SceneTool = {
  definition: proposeLedgerDefinition,
  readOnly: false,
  drafts: true,
  async card(args, { scope }) {
    if (scope !== 'home') return malformed();
    decodeLedgerProposal(args);
    return { kind: 'ledgerProposal', targetLedgerId: null };
  },
};
