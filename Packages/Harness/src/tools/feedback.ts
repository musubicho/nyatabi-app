import { graphemeCount, trimSwift } from '../foundation.ts';
import { fail, object } from './support/parse.ts';
import type { SceneTool } from './support/sceneTool.ts';

const MAX_TITLE = 80;
const MAX_PART = 1000;
const MAX_CARDS = 5;

function part(args: Record<string, unknown>, key: string, max: number): string {
  const value = trimSwift(typeof args[key] === 'string' ? args[key] as string : '', 'whitespacesAndNewlines');
  if (!value) fail(`Write ${key}.`);
  if (graphemeCount(value) > max) fail(`Keep ${key} within ${max} characters.`);
  return value;
}

export const feedbackTool: SceneTool = {
  // A report changes no records, so a completed ledger keeps it.
  readOnly: true,
  definition: {
    name: 'feedback',
    execution: 'either',
    label: 'Feedback card',
    description: 'Card the user taps Send on to report an app bug: when they ask, or when an action kept failing or a card said done but nothing changed.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['title', 'happened', 'expected', 'actual'],
      properties: {
        title: { type: 'string', description: `One line naming the problem, at most ${MAX_TITLE} characters.` },
        happened: { type: 'string', description: 'What the user did and what the app showed, in order.' },
        expected: { type: 'string', description: 'What should have happened.' },
        actual: { type: 'string', description: 'What happened instead.' },
        cards: { type: 'array', maxItems: MAX_CARDS, items: { type: 'string' }, description: 'Ids of the cards involved, from <cards> or earlier results.' },
      },
    },
    instructions: 'Write in the user\'s language: they read the card before sending it. State only what you saw, never a guessed cause. When unsure whether the app is at fault, ask once whether to report it instead of calling. Nothing is sent until the user taps Send: never say it was sent.',
  },
  async card(args, { reader, conversationId }) {
    const input = object(args);
    part(input, 'title', MAX_TITLE);
    for (const key of ['happened', 'expected', 'actual']) part(input, key, MAX_PART);
    const ids = input.cards === undefined ? [] : Array.isArray(input.cards) ? input.cards.map(String) : fail('cards takes a list of card ids.');
    if (ids.length > MAX_CARDS) fail(`Name at most ${MAX_CARDS} cards.`);
    if (ids.length) {
      const known = new Set((await reader.proposalCards(conversationId)).map(card => card.id));
      const missing = ids.filter(id => !known.has(id));
      if (missing.length) fail(`No card ${missing.join(', ')} in this chat; use ids from <cards>.`);
    }
    return { kind: 'feedback', targetLedgerId: null };
  },
};
