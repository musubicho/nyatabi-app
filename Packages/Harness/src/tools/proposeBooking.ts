import type { ToolDefinition } from './support/types.ts';
import { checkFields, takesFields, text } from './support/schema.ts';
import { planSchema } from './support/planSchema.ts';
import { expenseSchema, validateExpense } from './proposeExpense.ts';
import { trimSwift } from '../foundation.ts';
import type { SceneTool, ValidationContext } from './support/sceneTool.ts';
import { PLACE_REF_SEE, withPlaceRef } from './support/turnPlaces.ts';
import { type Json, fail, findPlan, malformed, object, optionalString, planNotFound, string, validatePlanItem } from './support/parse.ts';

const paymentSchema = withPlaceRef(expenseSchema);

export const bookingSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['booking'],
  properties: {
    plan: text('Title of the plan in <plans> this booking fills; omit to add a new plan.'),
    plan_date: text('Start date yyyy-MM-dd of that plan; only when two plans share the title.'),
    booking: { ...withPlaceRef(planSchema), required: [...planSchema.required, 'startDate'], description: 'What the confirmation says.' },
    payment: takesFields('propose_expense', paymentSchema, 'Amount already charged, as the propose_expense fields (merchant, amount, currency, payer, occurred_at…) without plan and plan_date; omit when unpaid or paid at the property.'),
  },
};

const bookingInstructions = `For booking confirmations in images or text. Link the matching plan in <plans>, ideas included; omit plan to add one. booking holds the confirmed title, dates, local times, confirmation number and the venue's name and city.
Include payment only for an amount the user says was already charged, never an invented one, dated when it was paid, with the current user as payer unless stated. ${PLACE_REF_SEE}`;

export const proposeBookingDefinition: ToolDefinition = {
  name: 'propose_booking',
  execution: 'either',
  label: "预订卡片",
  description: 'Create one pending card that fills or adds the plan a booking confirmation is for and records its prepayment.',
  parameters: bookingSchema,
  instructions: bookingInstructions,
};

const KIND_NAMES: Record<string, string> = { flight: '航班', train: '火车', bus: '巴士', lodging: '住宿', meal: '餐饮', sight: '游玩', other: '其他' };

async function validateBooking(args: Json, ledgerId: string, context: ValidationContext): Promise<void> {
  const facts = await context.reader.ledgerFacts(ledgerId);
  if (facts?.ledger.startsOn == null) fail('这个账本没有行程');
  const booking = object(args.booking);
  if (optionalString(booking, 'startDate') === undefined) fail('预订要有日期');
  const { kind, title } = validatePlanItem(booking, facts!.ledger);
  for (const key of ['timeZone', 'endTimeZone']) optionalString(booking, key);
  if (booking.endPlace !== undefined && booking.endPlace !== null) string(object(booking.endPlace), 'name');
  const confirmation = trimSwift(optionalString(booking, 'confirmation') ?? '', 'whitespacesAndNewlines');
  const plans = facts!.plans ?? [];
  const target = optionalString(args, 'plan');
  const date = optionalString(args, 'plan_date');
  if (target === undefined) {
    if (date !== undefined) malformed();
    if (findPlan(plans, title, undefined).length) fail(`「${title}」已经在行程里，请用 plan 指明要更新哪一条`);
  } else {
    const name = trimSwift(target, 'whitespacesAndNewlines');
    const matches = findPlan(plans, name, date).filter(plan => plan.canceledAt == null);
    if (!matches.length) planNotFound(name, plans.filter(plan => plan.canceledAt == null));
    if (matches.length > 1) fail(`有 ${matches.length} 个「${name}」，请用 plan_date 写明是哪一天的`);
    const plan = matches[0];
    if (plan.kind !== kind) fail(`「${name}」是${KIND_NAMES[plan.kind as string]}，预订是${KIND_NAMES[kind]}`);
    if (confirmation && trimSwift((plan.confirmation as string | null) ?? '', 'whitespacesAndNewlines') === confirmation) fail('这个预订已经在行程里');
  }
  if (args.payment !== undefined && args.payment !== null) {
    checkFields(args.payment, paymentSchema, 'payment', 'propose_expense');
    await validateExpense(object(args.payment), ledgerId, context);
  }
}

export const proposeBookingTool: SceneTool = {
  definition: proposeBookingDefinition,
  readOnly: false,
  drafts: true,
  async card(args, context) {
    if (context.scope !== 'ledger') return malformed();
    if (!context.ledgerId) malformed();
    await validateBooking(object(args), context.ledgerId!, context);
    return { kind: 'booking', targetLedgerId: null };
  },
};
