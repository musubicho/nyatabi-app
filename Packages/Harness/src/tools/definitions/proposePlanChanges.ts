import type { ToolDefinition } from './types.ts';
import { text } from './schema.ts';

export const PLAN_CHANGE_ACTIONS = ['reschedule', 'cancel', 'restore', 'edit_note', 'relocate'];

export const planChangesSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['changes'],
  properties: {
    changes: {
      type: 'array',
      minItems: 1,
      maxItems: 8,
      description: 'Changes to existing plans, one per plan.',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['plan', 'action'],
        properties: {
          plan: text('Title of an existing plan, as written in <plans>.'),
          date: text('Current start date yyyy-MM-dd of that plan; only when two plans share the title.'),
          action: { type: 'string', enum: PLAN_CHANGE_ACTIONS, description: 'restore only applies to canceled plans.' },
          startDate: text('New start date yyyy-MM-dd (reschedule).'),
          startTime: text('New start time HH:mm, local time (reschedule).'),
          endDate: text('New end date yyyy-MM-dd (reschedule).'),
          endTime: text('New end time HH:mm, local time (reschedule).'),
          note: text('New note; an empty string clears it (edit_note).'),
          location: text('New place name (relocate).'),
        },
      },
    },
  },
} as const;

const planChangesInstructions = `When the user wants to reschedule, cancel, restore, relocate or change the note of existing plans, put all the changes on one pending card with this tool; never say a change is made before the user confirms it. Name each plan by its title in <plans>, adding date only when two plans share a title. For reschedule give only the fields that change; a multi-day plan keeps its length when only the start date moves.`;

export const proposePlanChangesDefinition: ToolDefinition = {
  name: 'propose_plan_changes',
  label: "改行程卡片",
  description: 'Put 1 to 8 changes to existing plans on one pending card; the user picks which to apply.',
  parameters: planChangesSchema,
  instructions: planChangesInstructions,
};
