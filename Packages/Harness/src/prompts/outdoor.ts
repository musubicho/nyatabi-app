import type { JevQuestion } from '../jev.ts';

export interface OutdoorPlan {
  title: string;
  kind: string;
  place: string | null;
}

const CRITERIA = {
  outdoor: 'Mostly outdoors: beaches, islands, parks, hikes, viewpoints, open-air markets, outdoor seating, walking a district.',
  indoor: 'Mostly indoors: museums, aquariums, malls, restaurants and cafes with indoor seating, shows, spas.',
  unsure: 'Not enough information to tell.',
};

export function outdoorQuestions(plans: OutdoorPlan[]): Record<string, JevQuestion> {
  return Object.fromEntries(plans.map((plan, index) => [`p${index}`, {
    type: 'choice',
    instructions: `Would rain spoil plan p${index} ("${plan.title}") because it mostly happens outdoors?`,
    criteria: CRITERIA,
  } satisfies JevQuestion]));
}

export const OUTDOOR_MIN_CONFIDENCE = 0.7;

export function outdoorState(plans: OutdoorPlan[]): string {
  return plans.map((plan, index) => `p${index}: ${plan.title} (${plan.kind}${plan.place ? `, at ${plan.place}` : ''})`).join('\n');
}
