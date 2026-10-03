import type { ToolDefinition } from './types.ts';
import { text } from './schema.ts';
import { planSchema } from './planSchema.ts';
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

const bookingInstructions = `When the user shares a booking confirmation (hotel, flight, train, tour, ticket) as a screenshot or text, use this tool, not propose_expense or propose_plan_changes.
Set plan to the title in <plans> of the plan it books (an unbooked stay for those nights, a flight or an idea) so that plan is updated; omit plan only when nothing matches, and a new plan is added.
booking holds what the confirmation says: the booked name as title, dates and local times, confirmation number, address in place.
Add payment only when the confirmation shows an amount already charged; "pay at the property" or unpaid means no payment. payment.occurred_at is when it was paid, not the stay or travel date. Payer: the current user unless the confirmation or the user says otherwise.`;

export const proposeBookingDefinition: ToolDefinition = {
  name: 'propose_booking',
  label: "预订卡片",
  description: 'Create one pending card that fills or adds the plan a booking confirmation is for and records its prepayment.',
  parameters: bookingSchema,
  instructions: bookingInstructions,
};
