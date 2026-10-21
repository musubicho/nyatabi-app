import type { JevQuestion } from '../jev.ts';

export interface OutdoorPlan {
  title: string;
  kind: string;
  place: string | null;
}

export const OUTDOOR_QUESTION: JevQuestion = {
  type: 'choice',
  instructions: 'Would rain spoil this travel plan because it mostly happens outdoors?',
  criteria: {
    outdoor: 'Mostly outdoors: beaches, islands, parks, hikes, viewpoints, open-air markets, outdoor seating, walking a district.',
    indoor: 'Mostly indoors: museums, aquariums, malls, restaurants and cafes with indoor seating, shows, spas.',
    unsure: 'Not enough information to tell.',
  },
};

export const OUTDOOR_MIN_CONFIDENCE = 0.7;

export function outdoorState(plans: OutdoorPlan[]): string {
  return plans.map((plan, index) => `p${index}: ${plan.title} (${plan.kind}${plan.place ? `, at ${plan.place}` : ''})`).join('\n');
}
