import type { ToolDefinition } from './support/types.ts';
import { text } from './support/schema.ts';
import { KINDS } from './support/planSchema.ts';
import type { LedgerFacts } from '../ports.ts';
import type { SceneTool } from './support/sceneTool.ts';
import { PLACE_REF_NOTE, placeRefSchema } from './support/turnPlaces.ts';
import { type Json, fail, malformed, object, planKey, validatePlanItem } from './support/parse.ts';

export const plansSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['plans'],
  properties: {
    plans: {
      type: 'array',
      minItems: 1,
      maxItems: 8,
      description: 'Plans to add; a plan without a date is an idea.',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['kind', 'title'],
        properties: {
          kind: { type: 'string', enum: KINDS, description: 'Plan type.' },
          title: text('Sight, restaurant or hotel name, flight or train number.'),
          place: {
            type: 'object',
            additionalProperties: false,
            required: ['name', 'area'],
            description: 'Where it is, for the map. Fill it for every sight, restaurant, hotel or station.',
            properties: {
              name: text('Place name.'),
              area: text('City or district, e.g. "本部", "那霸", "Kyoto".'),
              ref: placeRefSchema,
            },
          },
          note: text('One line: reservation needed, last entry, closing days.'),
          startDate: text('Date yyyy-MM-dd; omit for an idea.'),
          startTime: text('Start time HH:mm, local time.'),
          endDate: text('End date yyyy-MM-dd when it spans days.'),
          endTime: text('End time HH:mm, local time.'),
        },
      },
    },
  },
} as const;

const plansInstructions = `For places near the user's current location, use search_nearby_places and propose plans only after the user picks. For other areas, when the user asks where to go or what to eat, search the web first when you can, then give 3 to 6 options with this tool instead of only listing them in text. Do not repeat plans already in <plans>. Put reservation needs, last entry times and closing days in note, and say in the reply that they came from a search. ${PLACE_REF_NOTE}`;

export const proposePlansDefinition: ToolDefinition = {
  name: 'propose_plans',
  execution: 'either',
  label: "行程卡片",
  description: 'Put 1 to 8 plans on one pending card; the user picks which to add. A plan without a date is an idea.',
  parameters: plansSchema,
  instructions: plansInstructions,
};

function validatePlans(args: Json, facts: LedgerFacts | null): void {
  const plans = Array.isArray(args.plans) ? args.plans.map(object) : malformed();
  if (plans.length < 1 || plans.length > 8) fail('一张行程卡片放 1 到 8 条');
  const existing = new Set((facts?.plans ?? []).filter(plan => plan.deletedAt == null).map(plan => planKey(plan.title as string)));
  const seen = new Set<string>();
  for (const plan of plans) {
    const { title } = validatePlanItem(plan, facts?.ledger);
    if (existing.has(planKey(title))) fail(`「${title}」已经在行程里`);
    if (seen.has(planKey(title))) fail(`「${title}」在卡片里重复了`);
    seen.add(planKey(title));
  }
}

export const proposePlansTool: SceneTool = {
  definition: proposePlansDefinition,
  readOnly: false,
  async card(args, { reader, scope, ledgerId }) {
    if (scope !== 'ledger') return malformed();
    if (!ledgerId) malformed();
    validatePlans(object(args), await reader.ledgerFacts(ledgerId!));
    return { kind: 'planProposal', targetLedgerId: null };
  },
};
