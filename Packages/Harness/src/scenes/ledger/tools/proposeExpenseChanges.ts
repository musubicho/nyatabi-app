import { graphemeCount } from '../../../foundation.ts';
import { expenseJournal } from '../../../journal.ts';
import { myParticipantId } from '../../../ledger/facts.ts';
import type { ExpenseRows, LedgerFacts, Row } from '../../../ports.ts';
import { expenseSchema, validateExpense } from '../../../tools/proposeExpense.ts';
import { type Json, code, fail, invalidAmount, invalidCurrency, malformed, object, optionalString, parseMinor, string } from '../../../tools/support/parse.ts';
import { text } from '../../../tools/support/schema.ts';
import type { CardContext, SceneTool } from '../../../tools/support/sceneTool.ts';
import type { ToolDefinition } from '../../../tools/support/types.ts';

const OPS = ['update', 'delete', 'reimburse', 'unreimburse', 'cashback', 'refund', 'move', 'delete_transfer'] as const;
type Op = typeof OPS[number];

const changeSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['op', 'version'],
  properties: {
    op: { type: 'string', enum: OPS, description: 'update replaces the bill with expense; reimburse marks the current user\'s share as paid back by a company or other third party; unreimburse removes that mark; cashback records card cashback on the current user\'s card payment; refund records money the merchant gave back; move moves the bill to another ledger; delete_transfer deletes a repayment.' },
    expense_id: text('Expense ID copied from query_expenses or get_expense; every op except delete_transfer.'),
    transfer_id: text('Repayment ID from the recent activity; only for delete_transfer.'),
    version: text('The version returned with that expense or repayment, copied unchanged.'),
    expense: { ...expenseSchema, description: 'Only for update: the complete corrected bill in the propose_expense format, keeping every field the user did not ask to change.' },
    amount: text('reimburse: the reimbursed amount when it is less than the whole share (decimal string in the bill currency); cashback: the cashback amount; refund: the refunded amount in the bill currency.'),
    item: text('refund only: the name of the line that was refunded, copied from get_expense; omit when the refund is for the bill as a whole.'),
    refunded_on: text('refund only: the local date yyyy-MM-dd the money came back; omit for today.'),
    ledger: text('move only: the exact name of the ledger to move the bill to.'),
    currency: text('cashback only: currency of the cashback when it differs from the bill, e.g. the card\'s home currency.'),
  },
};

const instructions = `Every change to recorded expenses or repayments goes through this card; it applies only after the user confirms. Find the bills with query_expenses or get_expense first and copy each id and version unchanged; a repayment's id and version are in the recent activity. Put everything the user asked for in one call, one entry per bill and op.
update sends the complete corrected bill in the propose_expense format, copying every field the user did not mention from get_expense, except occurred_at and ends_at: omit them to keep the stored times, or give a new local time yyyy-MM-ddTHH:mm without an offset. Places cannot change here; ask the user to edit the place in the app.reimburse means a company or another third party paid the current user back; money between members is a repayment instead. It only marks the current user's own share: say that anyone else marks their share on their own device. When the company paid for the whole group and the current user paid, combine an update whose treat has the payer cover everyone with a reimburse of the payer's whole share.
refund adds a negative line: with item it lowers only the people who shared that line, in their original weights; without item it lowers everyone's share in proportion to what each person owes now. The payer gets the money back through the balances.
move takes the bill out of this ledger and into another one the user named; the app matches members by name and asks the user about anyone missing. Only name another ledger when the user asked to move a bill; an unknown name returns the list to ask with.
If it is unclear whether money came back from a merchant refund or a company reimbursement, ask in text first.`;

export const proposeExpenseChangesDefinition: ToolDefinition = {
  name: 'propose_expense_changes',
  execution: 'either',
  label: '改账卡片',
  description: 'Create one pending card that edits, deletes, refunds, moves, marks reimbursed or adds cashback to recorded expenses, or deletes repayments.',
  parameters: {
    type: 'object', additionalProperties: false, required: ['changes'],
    properties: { changes: { type: 'array', minItems: 1, maxItems: 20, items: changeSchema } },
  },
  instructions,
};

const live = (rows: Row[]) => rows.filter(row => row.deletedAt == null);

function share(row: ExpenseRows, participantId: string): bigint {
  const lineIds = new Set(row.lines.map(line => String(line.id)));
  return expenseJournal({ expense: row.expense, expenseLine: row.lines, lineConsumer: row.consumers.filter(c => lineIds.has(String(c.lineId))), expensePayment: row.payments })
    .filter(entry => entry.lineId != null && entry.participantId === participantId)
    .reduce((sum, entry) => sum - entry.amountMinor, 0n);
}

function current(found: Row | undefined, version: string, label: string): void {
  if (!found) fail(`${label} is not in this ledger; read it again with query_expenses.`);
  if (String(found!.version) !== version) fail(`${label} changed since you read it; read it again and copy the new version.`);
}

function money(raw: string, currency: string): bigint {
  const minor = parseMinor(raw, currency);
  if (minor === null || minor <= 0n) invalidAmount(raw);
  return minor!;
}

const normalized = (name: unknown) => String(name ?? '').trim().toLowerCase();

function validateRefund(entry: Json, row: ExpenseRows, currency: string, updated: boolean): void {
  const minor = money(string(entry, 'amount'), currency);
  const day = optionalString(entry, 'refunded_on');
  if (day !== undefined && !/^\d{4}-\d{2}-\d{2}$/.test(day)) fail(`refunded_on must be a local date yyyy-MM-dd, not "${day}".`);
  const total = row.lines.reduce((sum, line) => sum + BigInt(String(line.amountMinor)), 0n);
  if (!updated && minor > total) fail(`The refund is more than the bill total.`);
  if (!updated && minor === total) fail(`That is the whole bill; if all of it came back, propose delete for this expense instead.`);
  const itemName = optionalString(entry, 'item');
  const items = row.lines.filter(line => line.kind === 'item');
  if (itemName !== undefined) {
    const item = items.find(line => normalized(line.name) === normalized(itemName));
    if (!item) fail(`"${itemName}" is not a line of this bill; its lines are ${items.map(line => String(line.name)).join(', ')}.`);
    if (!updated && minor > BigInt(String(item!.amountMinor))) fail(`The refund is more than that line (${String(item!.amountMinor)} minor units of ${currency}).`);
    return;
  }
}

async function validateMove(entry: Json, context: CardContext): Promise<void> {
  const name = string(entry, 'ledger');
  const others = (await context.reader.activeLedgers()).filter(ledger => String(ledger.id) !== context.ledgerId);
  if (normalized((await context.reader.ledger(context.ledgerId!))?.name) === normalized(name)) fail('The bill is already in that ledger.');
  const matches = others.filter(ledger => normalized(ledger.name) === normalized(name));
  if (matches.length > 1) fail(`There is more than one ledger named "${name}"; ask the user to rename one in the app.`);
  if (matches.length === 0) {
    fail(others.length ? `No ledger is named "${name}". The user's other ledgers: ${others.map(ledger => String(ledger.name)).join(', ')}.` : 'The user has no other ledger to move it to.');
  }
}

async function validateChange(entry: Json, facts: LedgerFacts, me: string | null, updated: Set<string>, context: CardContext): Promise<void> {
  const op = string(entry, 'op') as Op;
  if (!OPS.includes(op)) malformed();
  const version = string(entry, 'version');
  if (op === 'delete_transfer') {
    if (entry.expense_id !== undefined) malformed();
    const id = string(entry, 'transfer_id');
    current(live(facts.transfers).find(row => String(row.id) === id), version, `Repayment ${id}`);
    return;
  }
  if (entry.transfer_id !== undefined) malformed();
  if (op !== 'refund' && (entry.item !== undefined || entry.refunded_on !== undefined)) malformed();
  if (op !== 'move' && entry.ledger !== undefined) malformed();
  const id = string(entry, 'expense_id');
  const row = facts.expenses.find(candidate => String(candidate.expense.id) === id && candidate.expense.deletedAt == null);
  current(row?.expense, version, `Expense ${id}`);
  const currency = String(row!.expense.currency);
  const amount = optionalString(entry, 'amount');
  switch (op) {
    case 'update':
      if (entry.expense === undefined) malformed();
      await validateExpense(object(entry.expense), context.ledgerId!, context);
      updated.add(id);
      return;
    case 'delete':
      return;
    case 'refund':
      validateRefund(entry, row!, currency, updated.has(id));
      return;
    case 'move':
      await validateMove(entry, context);
      return;
    case 'reimburse': {
      if (!me) fail('The current user is not a member of this ledger, so there is no share to mark.');
      const minor = amount === undefined ? null : money(amount, currency);
      // An update of the same bill can change the share; the app checks it when the card is accepted.
      if (updated.has(id)) return;
      const mine = share(row!, me!);
      if (mine <= 0n) fail('The current user has no share in this bill, so nothing of theirs can be reimbursed.');
      if (minor !== null && minor > mine) fail(`The reimbursed amount is more than the current user's share (${amount} ${currency}).`);
      return;
    }
    case 'unreimburse':
      if (!me || !live(facts.reimbursements ?? []).some(r => String(r.expenseId) === id && String(r.participantId) === me)) {
        fail('This bill has no reimbursement on the current user\'s share.');
      }
      return;
    case 'cashback': {
      const cashbackCurrency = code(optionalString(entry, 'currency') ?? currency);
      if (graphemeCount(cashbackCurrency) !== 3) invalidCurrency(cashbackCurrency);
      money(string(entry, 'amount'), cashbackCurrency);
      if (!me || !row!.payments.some(p => String(p.participantId) === me && p.method === 'card')) {
        fail('Cashback goes on the current user\'s own card payment, and this bill has none.');
      }
      return;
    }
  }
}

export const proposeExpenseChangesTool: SceneTool = {
  definition: proposeExpenseChangesDefinition,
  readOnly: false,
  async card(args, context) {
    if (context.scope !== 'ledger' || !context.ledgerId) return malformed();
    const changes = object(args).changes;
    if (!Array.isArray(changes) || changes.length === 0 || changes.length > 20) malformed();
    const facts = await context.reader.ledgerFacts(context.ledgerId);
    if (!facts) malformed();
    const me = myParticipantId(facts!, context.env.actorId);
    const updated = new Set<string>();
    for (const entry of changes as unknown[]) await validateChange(object(entry), facts!, me, updated, context);
    return { kind: 'expenseChanges', targetLedgerId: null };
  },
};
