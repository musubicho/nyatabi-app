import type { ToolDefinition } from '../support/types.ts';
import { text } from '../support/schema.ts';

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
          location: text('Place name and city, e.g. "Nijo Castle, Kyoto" (relocate).'),
        },
      },
    },
  },
} as const;

const planChangesInstructions = `Combine requested changes into one card. relocate is the only way to set or fix a plan's place; never use edit_note for it. Copy each plan title from <plans>, adding date for duplicate titles. For rescheduling, supply changed fields only; moving just the start date preserves a multi-day plan's length.`;

export const proposePlanChangesDefinition: ToolDefinition = {
  name: 'propose_plan_changes',
  execution: 'either',
  label: "改行程卡片",
  description: 'Put 1 to 8 changes to existing plans on one pending card; the user picks which to apply.',
  parameters: planChangesSchema,
  instructions: planChangesInstructions,
};
