import { catalog, findOperation, findScreen } from '../app/catalog.ts';
import { checkSettingChanges } from './proposeSettingsChange.ts';
import { showCardTool } from './showCard.ts';
import { fail, object } from './support/parse.ts';
import type { CardContext, SceneTool, ToolContext } from './support/sceneTool.ts';

// tools.run: what the user can do in the app, by its id in the catalog's operations. A direct operation runs on the phone at once and
// its message offers undo; a confirm one becomes a card, the card tool's own (routed there with its arguments) or the generic one;
// an open-only one is a one-line card to its screen. Design: docs/ryugi/specs/2026-12-29-app-operations-design.md.

function parse(args: unknown) {
  const input = object(args);
  const operation = typeof input.id === 'string' ? findOperation(input.id) : undefined;
  if (!operation) fail(`"${String(input.id)}" is not an operation in <app_catalog>; app_guide lists them by group.`);
  const inner = input.args ?? {};
  if (typeof inner !== 'object' || Array.isArray(inner)) fail('args takes an object.');
  return { operation: operation!, args: inner as Record<string, unknown> };
}

const navigation = (screen: string) => `export default function Body() { return (<Footer><OpenScreen screen="${screen}" /></Footer>); }`;

export const runOperationTool: SceneTool = {
  // Operations that change a done ledger are refused one by one (whenDone), so reopening and exporting still work there.
  readOnly: true,
  positional: ['id', 'args'],
  route(args) {
    const { operation, args: inner } = parse(args);
    return operation.via ? { name: operation.via, args: { ...inner, ...operation.fixed } } : null;
  },
  describes: () => catalog.operations.filter(operation => operation.risk !== 'open-only').map(operation => ({
    name: operation.id, description: operation.summary,
    ...(operation.via ? { via: operation.via, ...(operation.fixed ? { fixed: operation.fixed } : {}) } : { parameters: operation.args }),
  })),
  definition: {
    name: 'run',
    execution: 'client',
    label: 'Operation',
    description: 'Run an operation from <app_catalog> operations: [D] runs at once and the user can undo it, [C] shows a card the user confirms, [N] opens its screen.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['id'],
      properties: {
        id: { type: 'string', minLength: 1, maxLength: 80 },
        args: { type: 'object', description: 'As tools.describe(id) gives them.' },
      },
    },
    instructions: [
      'Return tools.describe(id) before the first run of an operation to see its args.',
      'Run [D] operations the user asked for without asking first, then say in one sentence what changed; the chat offers undo.',
      'A [C] card has done nothing until the user confirms it; never say it did. [N] is only for the user: say what they do there.',
      'Asked where or how to do something an operation does: run it ([C] only shows its card, [N] only opens the screen); do not describe the path and offer a card.',
    ].join('\n'),
  },
  async card(args, context) {
    const { operation, args: input } = parse(args);
    const ctx = context as CardContext & Partial<ToolContext>;
    if (operation.scope === 'ledger' && ctx.scope !== 'ledger') fail(`${operation.id} acts on a ledger: run it from that ledger's chat.`);
    if (operation.risk === 'open-only') {
      if (!operation.screen) fail(`Only the user can do this: ${operation.howTo}`);
      return showCardTool.card!({ icon: 'settings', title: findScreen(operation.screen!)!.path, source: navigation(operation.screen!) }, context);
    }
    if (ctx.ledgerId && !operation.whenDone && (await ctx.reader.ledger(ctx.ledgerId))?.archivedAt != null) {
      fail('This ledger is completed and read-only. Reopen it (ledger.reopen) before changing it.');
    }
    const problem = ctx.checkArguments?.({ name: operation.id, execution: 'client', label: operation.id, description: operation.summary, parameters: operation.args! }, input);
    if (problem) fail(problem);
    // Operations whose arguments name catalog entries get the same per-entry checks as their card tool.
    if (operation.id === 'settings.change') input.changes = await checkSettingChanges(input.changes, ctx);
    const targetLedgerId = operation.scope === 'ledger' ? ctx.ledgerId : null;
    if (operation.risk === 'confirm') return { kind: 'operationProposal', targetLedgerId, payload: JSON.stringify({ v: 1, id: operation.id, args: input }) };
    const runOnPhone = ctx.host?.runOperation;
    if (!runOnPhone) fail('Operations are not available on this device.');
    // The app gets the chat's ledger even for a global operation: ledger settings change the ledger the chat is about.
    // call names this call for good (the run and the inner call id): a recovered turn reruns its script, and the app answers a call it
    // already ran from its record instead of running it again.
    const call = `${ctx.runId ?? ''}:${ctx.toolCallId ?? ''}`;
    const reply = await runOnPhone!({ id: operation.id, args: input, ledgerId: ctx.ledgerId ?? null, call }, ctx.toolCallId ?? '', ctx.signal ?? new AbortController().signal);
    if ('error' in reply) fail(reply.error);
    return { kind: 'operationDone', targetLedgerId, payload: JSON.stringify({ v: 1, id: operation.id, args: input, ...reply }) };
  },
};
