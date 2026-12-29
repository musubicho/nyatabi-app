import { graphemeCount } from '../foundation.ts';
import { CardCompileError, CARD_SOURCE_LIMIT, closePartial, compileCard } from '../cards/compile.ts';
import { CARD_ICONS } from '../cards/components.ts';
import { CardRuntimeError, cardSession } from '../cards/runtime.ts';
import { findSetting } from '../app/catalog.ts';
import { cardDeclarations, CardValidationError, isNavigationOnly, validateCardTree } from '../cards/validate.ts';
import { fail, object } from './support/parse.ts';
import type { CardContext, SceneTool } from './support/sceneTool.ts';

/** The most JSON a card's data may hold. */
export const CARD_DATA_LIMIT = 64 * 1024;

/** Musubi icons a card's header can carry, by their asset name without the musubi- prefix. */


/** What a uiCard message stores: the program and data to run it again, and the last tree and hooks to draw it without running it. */
export interface UICardPayload {
  v: 1;
  head: { icon?: string; eyebrow?: string; title?: string };
  program: string;
  data: unknown;
  tree: unknown[];
  hooks: unknown;
  compact: boolean;
}

function text(input: Record<string, unknown>, key: string, limit: number): string | undefined {
  const value = input[key];
  if (value === undefined || value === null) return undefined;
  if (typeof value !== 'string' || !value.trim() || graphemeCount(value) > limit) fail(`${key} takes text of 1 to ${limit} characters.`);
  return (value as string).trim();
}

/**
 * The draft of a card the model is still writing: its header and the program compiled from the source written so far, closed
 * where it is cut. The app runs it without data (placeholders where data is read) and draws it read-only. Nothing is drawn until
 * the source compiles to something; a frame that stops compiling keeps the last one (the stream skips nulls).
 */
export function draftCard(partial: unknown): { head: UICardPayload['head']; program: string } | null {
  if (!partial || typeof partial !== 'object') return null;
  const input = partial as Record<string, unknown>;
  if (typeof input.source !== 'string' || !input.source.includes('<')) return null;
  let program: string;
  try { program = compileCard(closePartial(input.source)); } catch { return null; }
  const head: UICardPayload['head'] = {};
  if (typeof input.icon === 'string' && (CARD_ICONS as readonly string[]).includes(input.icon)) head.icon = input.icon;
  for (const key of ['eyebrow', 'title'] as const) if (typeof input[key] === 'string' && input[key]) head[key] = input[key] as string;
  return { head, program };
}

export const showCardTool: SceneTool = {
  // It changes no records itself: a bound setting changes when the user taps it, as on its screen.
  readOnly: true,
  endsTurn: true,
  drafts: true,
  draftArguments: draftCard,
  // Declared whole; its components come with tools.describe('show_card') (PRELUDE_ON_DESCRIBE in modes/code/declarations.ts).
  prelude: cardDeclarations(),
  definition: {
    name: 'show_card',
    execution: 'client',
    label: 'Card',
    description: 'A card the user acts on, composed in TSX from our components and run on the phone. Where or how to find a screen or a setting (Pro or [N] too): a card with only <OpenScreen>, not the path in words. Several settings with a tradeoff, figures with a switch to act on, or questions to ask before you act: a card.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['source'],
      properties: {
        icon: { type: 'string', enum: [...CARD_ICONS] },
        eyebrow: { type: 'string', description: 'Small line above the title.' },
        title: { type: 'string' },
        data: { type: 'object', description: 'JSON the card reads as props.data: what the script read, already computed. At most 64 KB.' },
        source: { type: 'string', maxLength: CARD_SOURCE_LIMIT, description: 'TSX with export default function Body({ data }).' },
      },
    },
    instructions: [
      'Use a card when text alone guides poorly: several related settings at once, settings that depend on each other, adjusting while seeing the effect, a figure or list with something to act on. <Setting> changes the setting when the user taps it; never say you changed it.',
      'Where to find a screen or a setting ([N], or Pro the user lacks): a card with only <OpenScreen>, drawn as a one-line button, not only the path in words.',
      'Not for a plain answer or one or two straightforward setting changes, which have their own settings card; several settings with a tradeoff to weigh, or a few questions before you act (inputs and Submit), are a card.',
      'Read tools.describe(\'show_card\') for the components first.',
      'Compute money in the script by the integer rule above and pass amounts in data as decimal strings; the card only shows them with <Money>.',
      'One or two sentences before the script; the card ends your reply. Submit sends the named inputs back as the user\'s next message.',
    ].join('\n'),
  },
  async card(args, context) {
    const input = object(args);
    const head = { icon: undefined as string | undefined, eyebrow: text(input, 'eyebrow', 40), title: text(input, 'title', 60) };
    if (input.icon !== undefined) {
      if (!(CARD_ICONS as readonly unknown[]).includes(input.icon)) fail(`icon takes one of: ${CARD_ICONS.join(', ')}.`);
      head.icon = input.icon as string;
    }
    const source = input.source;
    if (typeof source !== 'string' || !source.trim()) fail('source takes the card\'s TSX.');
    const data = input.data ?? null;
    if (data !== null && (typeof data !== 'object' || Array.isArray(data))) fail('data takes an object.');
    const dataJSON = JSON.stringify(data);
    if (dataJSON.length > CARD_DATA_LIMIT) fail(`data can be at most 64 KB of JSON; it has ${Math.ceil(dataJSON.length / 1024)} KB. Pass only what the card shows.`);
    // A setting the card reads by a literal id must exist here; a typo would read null and take the wrong branch without a word.
    for (const [, , id] of (source as string).matchAll(/\buseSetting\(\s*(['"`])([^'"`]+)\1\s*\)/g)) {
      const setting = findSetting(id);
      if (!setting) fail(`useSetting("${id}"): not a setting in <app_catalog>.`);
      if (setting!.scope === 'ledger' && context.scope !== 'ledger') fail(`useSetting("${id}"): "${id}" belongs to a ledger; read it only in a ledger chat.`);
    }
    let program: string;
    try { program = compileCard(source as string); } catch (error) {
      if (error instanceof CardCompileError) fail(error.message);
      throw error;
    }
    const { host, signal, runId, toolCallId } = context as CardContext & Partial<{ host: { code?: Parameters<typeof cardSession>[0] }; signal: AbortSignal; runId: string; toolCallId: string }>;
    if (!host?.code) fail('Cards are not available on this device.');
    const settings = await context.reader.appSettings?.(context.ledgerId) ?? {};
    const session = cardSession(host!.code!, `${runId ?? 'card'}:card:${toolCallId ?? 'x'}`, program!, signal ?? new AbortController().signal);
    let rendered;
    try {
      rendered = await session.render({ data, settings });
    } catch (error) {
      if (error instanceof CardRuntimeError) fail(`The card failed while rendering: ${error.message}`);
      throw error;
    } finally {
      session.close();
    }
    try { validateCardTree(rendered!.tree, { scope: context.scope }); } catch (error) {
      if (error instanceof CardValidationError) fail(error.message);
      throw error;
    }
    const payload: UICardPayload = { v: 1, head: Object.fromEntries(Object.entries(head).filter(([, value]) => value !== undefined)), program: program!, data,
      tree: rendered!.tree, hooks: rendered!.hooks, compact: isNavigationOnly(rendered!.tree) };
    return { kind: 'uiCard', targetLedgerId: null, payload: JSON.stringify(payload) };
  },
};
