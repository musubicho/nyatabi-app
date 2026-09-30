import { foundationJSON } from '../foundation.ts';
import { formInput } from './ledgerForm.ts';

export const planFormTool = {
  name: "fill_plan_form",
  label: "填写行程表单",
  description: 'Fill every field of the current plan draft, keeping what the user already entered. Does not save the plan.',
  resultText: 'The draft is ready; the plan is saved only after the user confirms.',
};

export interface PlanTrip {
  startsOn?: string | null;
  endsOn?: string | null;
  timeZone?: string | null;
}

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
