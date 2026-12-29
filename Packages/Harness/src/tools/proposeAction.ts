import { resolveLedger } from './proposeExpense.ts';
import { fail, object, optionalString, string } from './support/parse.ts';
import type { SceneTool } from './support/sceneTool.ts';

export const ACTIONS = ['export_excel', 'invite_link', 'share_itinerary', 'stop_itinerary_shares', 'mark_done', 'reopen'] as const;
type Action = typeof ACTIONS[number];

// Actions that change nothing in the ledger's records, so a completed ledger keeps them (reopen is how it stops being completed).
const COMPLETED_OK = new Set<Action>(['export_excel', 'reopen']);
const TRIP_ONLY = new Set<Action>(['share_itinerary', 'stop_itinerary_shares']);

const validDay = (day: string) => /^\d{4}-\d{2}-\d{2}$/.test(day) && new Date(`${day}T00:00:00Z`).toISOString().startsWith(day);

export const proposeActionTool: SceneTool = {
  // Offered in completed ledgers too; card() lets only export and reopen through there.
  readOnly: true,
  definition: {
    name: 'propose_action',
    execution: 'either',
    label: 'Action card',
    description: 'Card with one button that runs an app action on a ledger when the user taps it.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['action'],
      properties: {
        action: {
          type: 'string', enum: [...ACTIONS],
          description: 'export_excel: Excel file to share or save. invite_link: share a link to join. share_itinerary: web link to the trip itinerary, or one day\'s route with date. stop_itinerary_shares: stop every itinerary link. mark_done: complete the ledger. reopen: a completed ledger.',
        },
        date: { type: 'string', description: 'share_itinerary only: YYYY-MM-DD within the trip, for that day\'s route.' },
        ledger: { type: 'string', description: 'Home chat only: the ongoing ledger, by name from <home>.' },
      },
    },
    instructions: 'When the user wants one of these done. Nothing runs until the tap: say what the button will do, never that it ran. Deleting a ledger is done by long-pressing it on the home screen; nearby invites and revoking links are on the ledger.invite screen (<OpenScreen>).',
  },
  async card(args, { reader, scope, ledgerId }) {
    const input = object(args);
    const action = string(input, 'action') as Action;
    if (!ACTIONS.includes(action)) fail(`Unknown action "${action}". Use one of: ${ACTIONS.join(', ')}.`);
    let target = ledgerId;
    if (scope === 'home') {
      if (action === 'reopen') fail('Reopen a completed ledger from its own chat: the user opens it from Done on the home screen.');
      if (input.ledger === undefined) fail('From the home chat, give ledger: the name of an ongoing ledger in <home>.');
      target = await resolveLedger(reader, input);
    } else if (input.ledger !== undefined) {
      fail('This chat acts on its own ledger; omit ledger.');
    }
    const ledger = target ? await reader.ledger(target) : null;
    if (!ledger) return fail('That ledger is not available.');
    const completed = ledger.archivedAt != null;
    if (completed && !COMPLETED_OK.has(action)) fail('This ledger is completed: only export_excel and reopen work here.');
    if (!completed && action === 'reopen') fail('This ledger is not completed; nothing to reopen.');
    const startsOn = ledger.startsOn as string | null, endsOn = ledger.endsOn as string | null;
    if (TRIP_ONLY.has(action) && !startsOn) fail('Itinerary links are for trips; this is a ledger without dates.');
    const date = optionalString(input, 'date');
    if (date !== undefined) {
      if (action !== 'share_itinerary') fail('date is only for share_itinerary.');
      if (!validDay(date!)) fail('date takes YYYY-MM-DD.');
      if ((startsOn && date! < startsOn) || (endsOn && date! > endsOn)) fail(`date must fall within the trip, ${startsOn} to ${endsOn}.`);
    }
    return { kind: 'actionProposal', targetLedgerId: scope === 'home' ? target : null };
  },
};
