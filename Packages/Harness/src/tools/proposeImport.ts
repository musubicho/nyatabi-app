import { trimSwift } from '../foundation.ts';
import type { Row } from '../ports.ts';
import { checkExpense, expenseSchema, resolveLedger } from './proposeExpense.ts';
import { decodeLedgerProposal, ledgerSchema } from './support/ledgerSchema.ts';
import { type Json, ProposalFailure, fail, object, validatePlanItem } from './support/parse.ts';
import { KINDS } from './support/planSchema.ts';
import { text } from './support/schema.ts';
import type { CardContext, SceneTool } from './support/sceneTool.ts';

export const IMPORT_LIMITS = { expenses: 3000, plans: 300, unrecognized: 300 };

const pick = (keys: readonly string[]) => Object.fromEntries(keys.map(key => [key, (expenseSchema.properties as Record<string, unknown>)[key]]));
const row = { type: 'integer', minimum: 1, description: 'Row number in the sheet (1 = first row), shown on the card.' };

// An imported expense is a recorded expense with fewer fields: one payer, an equal split among consumers or exact shares.
const importExpenseSchema = {
  type: 'object', additionalProperties: false, required: ['merchant', 'amount', 'currency', 'payer', 'occurred_at'],
  properties: {
    row,
    ...pick(['merchant', 'amount', 'currency', 'payer', 'consumers', 'shares', 'category', 'note', 'original_amount', 'original_currency']),
    occurred_at: text('Local yyyy-MM-dd, or yyyy-MM-ddTHH:mm when the file has a time.'),
  },
};

const importPlanSchema = {
  type: 'object', additionalProperties: false, required: ['kind', 'title'],
  properties: {
    row,
    kind: { type: 'string', enum: KINDS },
    title: text('Sight, restaurant or hotel name, flight or train number; the area too when the file has it.'),
    note: text('One line from the file: confirmation number, address, remarks.'),
    startDate: text('yyyy-MM-dd.'), startTime: text('HH:mm local.'), endDate: text('yyyy-MM-dd.'), endTime: text('HH:mm local.'),
  },
};

export const proposeImportSchema = {
  type: 'object', additionalProperties: false, required: ['file', 'expenses'],
  properties: {
    file: text('The file id the rows came from.'),
    new_ledger: {
      ...ledgerSchema,
      required: ['name', 'currency', 'members', 'myName'],
      description: 'Create this ledger for the import; omit to import into an existing one. startsOn and endsOn make it a trip.',
      properties: {
        ...ledgerSchema.properties,
        members: { ...ledgerSchema.properties.members, description: 'Everyone else in the file, by the names it uses.' },
        myName: text('Which name in the file is the user; payer and shares use it.'),
        timeZone: text('IANA time zone of the trip, e.g. Asia/Tokyo.'),
      },
    },
    ledger: text('Home chat only: the existing ledger to import into, by name.'),
    expenses: { type: 'array', maxItems: IMPORT_LIMITS.expenses, items: importExpenseSchema },
    plans: { type: 'array', maxItems: IMPORT_LIMITS.plans, items: importPlanSchema, description: 'Trips only: itinerary rows.' },
    unrecognized: {
      type: 'array', maxItems: IMPORT_LIMITS.unrecognized, description: 'Every data row left out (repayments, totals, rows you could not read), so the user sees what was skipped; not headers or blank rows.',
      items: { type: 'object', additionalProperties: false, required: ['row', 'reason'], properties: { row, reason: text('Short, in <response_language>.') } },
    },
  },
};

// The people expenses may name: the ledger's members, or for a new ledger the user (myName) and the members it lists.
function newLedgerPeople({ myName, members }: { myName?: string; members: string[] }): Row[] {
  if (!myName) return fail('new_ledger.myName must say which name in the file is the user.');
  return [myName, ...members].map((name, index) => ({ id: `import-${index}`, name, isGuest: false }));
}

async function target(args: Json, context: CardContext) {
  const isNew = args.new_ledger !== undefined && args.new_ledger !== null;
  if (isNew && args.ledger !== undefined) fail('Give new_ledger or ledger, not both.');
  if (isNew) {
    const ledger = decodeLedgerProposal(object(args.new_ledger));
    return { ledgerId: null, people: newLedgerPeople(ledger), trip: ledger.startsOn !== undefined ? { startsOn: ledger.startsOn, endsOn: ledger.endsOn } : undefined };
  }
  let ledgerId = context.ledgerId;
  if (context.scope === 'home') {
    if (args.ledger === undefined) fail('From the home chat, give new_ledger, or ledger with the name of an ongoing ledger.');
    ledgerId = await resolveLedger(context.reader, args);
  } else if (args.ledger !== undefined) {
    fail('This chat imports into its own ledger; omit ledger, or give new_ledger for a new one.');
  }
  const facts = ledgerId ? await context.reader.ledgerFacts(ledgerId) : null;
  if (!facts) return fail('That ledger is not available.');
  if (facts.ledger.archivedAt != null) fail('This ledger is completed and read-only. Reopen it in the app before importing.');
  const people = facts.participants.filter(person => person.deletedAt == null);
  return { ledgerId: context.scope === 'home' ? ledgerId : null, people, trip: facts.ledger.startsOn != null ? facts.ledger : undefined };
}

// Which entry failed, by index and source row, so a script can fix that row and call again.
function at<T>(label: string, entry: Json, index: number, check: () => T): T {
  try { return check(); } catch (error) {
    if (!(error instanceof ProposalFailure)) throw error;
    const source = typeof entry.row === 'number' ? ` (row ${entry.row})` : '';
    return fail(`${label}[${index}]${source}: ${error.message}`);
  }
}

export const proposeImportTool: SceneTool = {
  readOnly: false,
  definition: {
    name: 'propose_import',
    execution: 'either',
    label: 'Import card',
    description: 'Card importing an attached file\'s rows as expenses and trip plans.',
    parameters: proposeImportSchema,
    instructions: `Read the whole file with read_file first, map every data row in the script, then call this once. Amounts are decimal strings in the expense currency; keep the file's currency per row. A Splitwise or Tricount row has who paid and each person's share: use shares when they are not equal. Name people as the file does; for a new ledger list them in new_ledger with myName for the user (ask when the file does not show which one they are). Repayments, totals and rows you cannot read go in unrecognized with a reason. A refund or return (a negative amount, 退款, 返品) cannot be an expense: take it off the purchase it refunds in the same file and list the refund row in unrecognized saying which purchase it reduced; a full refund leaves the purchase out too, listed in unrecognized as refunded; a refund with no purchase in the file goes in unrecognized. Say what Import will add, the skipped rows too: until the user taps it nothing is recorded.`,
  },
  async card(args, context) {
    const input = object(args);
    if (typeof input.file !== 'string' || !input.file) fail('file must be the attached file id.');
    const { ledgerId, people, trip } = await target(input, context);
    const expenses = Array.isArray(input.expenses) ? input.expenses.map(object) : fail('expenses must be a list.');
    const plans = input.plans === undefined ? [] : Array.isArray(input.plans) ? input.plans.map(object) : fail('plans must be a list.');
    if (!expenses.length && !plans.length) fail('Nothing to import: give expenses or plans.');
    if (expenses.length > IMPORT_LIMITS.expenses) fail(`At most ${IMPORT_LIMITS.expenses} expenses per card; split the file.`);
    if (plans.length && !trip) fail('Plans need a trip: give new_ledger startsOn and endsOn, or import into a trip.');
    expenses.forEach((expense, index) => at('expenses', expense, index, () => checkExpense(expense, null, people, context.env)));
    plans.forEach((plan, index) => at('plans', plan, index, () => validatePlanItem(plan, trip as Row | undefined)));
    const names = new Set(people.map(person => trimSwift(String(person.name), 'whitespacesAndNewlines').toLowerCase()));
    if (names.size !== people.length) fail('Members must have different names.');
    return { kind: 'importProposal', targetLedgerId: ledgerId };
  },
};
