import { askJev, type JevCall, JEV_LIMITS } from '../../jev.ts';

export type ShareIntent = 'place' | 'booking' | 'expense' | 'other';

export interface SharePage {
  url: string;
  title: string;
  type: string;
  text: string;
  note: string;
  target: { kind: 'trip' | 'ledger'; name: string; dates?: string };
}

export const SHARE_TEXT_LIMIT = 1500;

const INTENTS: Record<ShareIntent, string> = {
  place: 'A place someone could go to: a restaurant, sight, shop, or a hotel or rental listing that is not yet booked',
  booking: 'A confirmation of something already booked: a flight, train, hotel stay, tour or ticket',
  expense: 'An order, receipt or bill for something already paid',
  other: 'Anything else, or the page does not say enough to tell',
};

export function shareState(page: SharePage): string {
  const target = page.target.kind === 'trip'
    ? `trip "${page.target.name}"${page.target.dates ? ` (${page.target.dates})` : ''}`
    : `ledger "${page.target.name}"`;
  return [
    `Shared link: ${page.url}`,
    ...(page.title ? [`Page title: ${page.title}`] : []),
    ...(page.type ? [`Page type: ${page.type}`] : []),
    ...(page.text ? [`Page text: ${page.text.slice(0, SHARE_TEXT_LIMIT)}`] : []),
    ...(page.note ? [`User note: ${page.note}`] : []),
    `Target: ${target}`,
  ].join('\n');
}

export async function routeShare(call: JevCall, page: SharePage, signal: AbortSignal): Promise<ShareIntent> {
  const answers = await askJev(call, shareState(page), {
    intent: { type: 'choice', instructions: 'What the shared page is to the user', criteria: INTENTS },
  }, signal);
  const answer = answers.intent;
  const choice = answer?.choice as ShareIntent | undefined;
  return choice && choice in INTENTS && (answer?.confidence ?? 0) >= JEV_LIMITS.min ? choice : 'other';
}
