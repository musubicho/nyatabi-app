import type { ToolDefinition } from '../support/types.ts';
import { text } from '../support/schema.ts';
import { planSchema } from '../support/planSchema.ts';
import { expenseSchema } from './proposeExpense.ts';

export const bookingSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['booking'],
  properties: {
    plan: text('Title of the plan in <plans> this booking fills; omit to add a new plan.'),
    plan_date: text('Start date yyyy-MM-dd of that plan; only when two plans share the title.'),
    booking: { ...planSchema, required: [...planSchema.required, 'startDate'], description: 'What the confirmation says.' },
    payment: { ...expenseSchema, description: 'Amount already charged; omit when unpaid or paid at the property.' },
  },
};

const bookingInstructions = `Use for booking confirmations in images or text. Link the matching plan in <plans>, including an idea; omit plan to add a new one. booking holds the confirmed title, dates, local times, confirmation number, and place with the hotel or venue name and city.
Include payment only for an amount the user says was already charged; never invent one. Use the payment date, and the current user as payer unless specified otherwise.`;

export const proposeBookingDefinition: ToolDefinition = {
  name: 'propose_booking',
  execution: 'either',
  label: "预订卡片",
  description: 'Create one pending card that fills or adds the plan a booking confirmation is for and records its prepayment.',
  parameters: bookingSchema,
  instructions: bookingInstructions,
};
