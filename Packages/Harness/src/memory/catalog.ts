export type Dimension = 'diet' | 'profile' | 'travel' | 'style';

export interface Feature {
  key: string;
  about: string;
  trigger?: string;
  resident: boolean;
  participants: boolean;
  statedOnly: boolean;
}

export const FEATURES: Feature[] = [
  { key: 'diet.restriction', about: 'a dietary regime such as vegetarian, vegan, halal or kosher', resident: true, participants: true, statedOnly: true },
  { key: 'diet.allergy', about: 'a food allergy', resident: true, participants: true, statedOnly: true },
  { key: 'diet.avoid', about: 'foods or ingredients they do not eat', resident: true, participants: true, statedOnly: true },
  { key: 'diet.taste', about: 'taste in food, such as how spicy or sweet they like it', trigger: 'choosing food, restaurants or dishes', resident: false, participants: true, statedOnly: false },
  { key: 'profile.health', about: 'a health or mobility condition, such as bad knees, motion sickness or pregnancy', resident: true, participants: true, statedOnly: false },
  { key: 'profile.basics', about: 'how they want to be called, where they live or which languages they speak', resident: true, participants: false, statedOnly: false },
  { key: 'profile.party', about: 'who they travel with, such as kids, elderly parents or a partner',
    trigger: 'planning that depends on who is coming, such as rooms, seats, tickets or group activities', resident: false, participants: false, statedOnly: false },
  { key: 'travel.lodging', about: 'hotel or lodging preferences', trigger: 'choosing or booking a hotel or a place to stay', resident: false, participants: false, statedOnly: false },
  { key: 'travel.transport', about: 'how they like to get around', trigger: 'getting from one place to another', resident: false, participants: false, statedOnly: false },
  { key: 'travel.pace', about: 'preferred travel pace or what time the day should start',
    trigger: 'planning a schedule, an itinerary or what to do on some day', resident: false, participants: false, statedOnly: false },
  { key: 'travel.interests', about: 'sights and activities they enjoy', trigger: 'finding sights, activities or things to do', resident: false, participants: false, statedOnly: false },
  { key: 'travel.budget', about: 'spending habits or budget level', trigger: 'prices, budget or how much to spend', resident: false, participants: false, statedOnly: false },
  { key: 'style.reply', about: "how they want the assistant's replies, such as short or detailed", resident: true, participants: false, statedOnly: false },
  { key: 'style.planning', about: 'planning style, such as fixed schedules or going with the flow',
    trigger: 'planning a schedule, an itinerary or what to do on some day', resident: false, participants: false, statedOnly: false },
];

const BY_KEY = new Map(FEATURES.map(feature => [feature.key, feature]));

export function feature(key: string): Feature | undefined {
  return BY_KEY.get(key);
}

export function dimensionOf(key: string): Dimension {
  return key.split('.', 1)[0] as Dimension;
}
