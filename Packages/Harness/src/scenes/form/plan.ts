import { foundationJSON, trimSwift } from '../../foundation.ts';
import { formInput } from '../../prompts/formBase.ts';
import { isLedgerDay } from '../../tools/support/dates.ts';
import { PLAN_KINDS, malformed, object, optionalString, string } from '../../tools/support/parse.ts';
import { planSchema } from '../../tools/support/planSchema.ts';
import type { FormScene, FormTool, PlanTrip } from '../types.ts';

export const planFormTool: FormTool = {
  name: "fill_plan_form",
  label: "填写行程表单",
  description: 'Fill every field of the current plan draft, keeping what the user already entered. Does not save the plan.',
  resultText: 'The draft is ready; the plan is saved only after the user confirms.',
};

export function planFormPrompt(trip: PlanTrip = {}): string {
  const range = trip.startsOn && trip.endsOn ? `This trip runs from ${trip.startsOn} to ${trip.endsOn}. ` : '';
  const zone = trip.timeZone ? `The default time zone is ${trip.timeZone}; leave timeZone empty when it matches. ` : '';
  return `You fill in the plan form and only handle the current unsaved plan: one flight, one stay, one meal or one sight.
When the user describes it in a sentence, a screenshot (ticket, hotel confirmation, reservation) or a change request, fill the form with fill_plan_form; when they ask for changes, keep the fields they did not mention.
The tool only fills the draft; it is saved only after the user confirms. Never say it is saved, and never record expenses or touch other plans.
Times are local: dates yyyy-MM-dd, times HH:mm. For flights and trains across time zones, use the departure zone in timeZone and the arrival zone in endTimeZone, both IANA names.
Lodging: startDate/startTime is check-in and endDate/endTime check-out. Transport: place is the departure and endPlace the arrival. Put flight number, seat and booking number in confirmation.
${range}${zone}Never invent details that are missing or unreadable in a screenshot. Each user message starts with <sent_at>, the user's local time and UTC offset; treat the latest one as now and never echo it.
Reply briefly: say what you filled in or ask for what is missing. Always reply in the language given in <response_language>.`;
}

export interface PlanFormDraft {
  kind: string;
  title: string;
  [key: string]: unknown;
}

export function planFormInput(draft: PlanFormDraft, text: string): string {
  return formInput(foundationJSON(draft, { sortedKeys: false }), text);
}

export function decodePlanDraft(args: unknown) {
  const source = object(args);
  const text = (key: string) => {
    const value = optionalString(source, key);
    return value === undefined ? undefined : trimSwift(value, 'whitespacesAndNewlines') || undefined;
  };
  const kind = string(source, 'kind');
  const title = text('title');
  if (!PLAN_KINDS.includes(kind) || !title) malformed();
  const day = (key: string) => { const value = text(key); return value !== undefined && isLedgerDay(value) ? value : undefined; };
  const clock = (key: string) => { const value = text(key); return value !== undefined && /^([01]\d|2[0-3]):[0-5]\d$/.test(value) ? value : undefined; };
  const zone = (key: string) => { const value = text(key); return value !== undefined && /^[A-Za-z_]+(\/[A-Za-z0-9_+-]+)+$/.test(value) ? value : undefined; };
  const place = (key: string) => {
    const raw = source[key];
    if (raw === undefined || raw === null) return undefined;
    const hint = object(raw);
    const field = (name: string) => { const value = optionalString(hint, name); return value === undefined ? undefined : trimSwift(value, 'whitespacesAndNewlines') || undefined; };
    const name = field('name');
    return name ? { name, branch: field('branch'), address: field('address'), area: field('area') } : undefined;
  };
  return {
    kind, title, startDate: day('startDate'), startTime: clock('startTime'), endDate: day('endDate'), endTime: clock('endTime'),
    timeZone: zone('timeZone'), endTimeZone: zone('endTimeZone'), confirmation: text('confirmation'), note: text('note'),
    place: place('place'), endPlace: place('endPlace'),
  };
}

export const planFormScene: FormScene = {
  kind: 'plan',
  tool: planFormTool,
  usage: 'planForm',
  event: 'plan_draft',
  schema: () => planSchema,
  prepare: async request => ({
    trip: false, decode: decodePlanDraft, prompt: planFormPrompt(request.trip), input: planFormInput(request.form as PlanFormDraft, request.text),
  }),
};
