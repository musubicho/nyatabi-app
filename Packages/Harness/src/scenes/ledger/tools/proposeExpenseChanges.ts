import { graphemeCount } from '../../../foundation.ts';
import { expenseJournal } from '../../../journal.ts';
import { myParticipantId } from '../../../ledger/facts.ts';
import type { ExpenseRows, LedgerFacts, Row } from '../../../ports.ts';
import { expenseSchema, validateExpense } from '../../../tools/proposeExpense.ts';
import { type Json, code, fail, invalidAmount, invalidCurrency, malformed, object, optionalString, parseMinor, string } from '../../../tools/support/parse.ts';
import { text } from '../../../tools/support/schema.ts';
import type { CardContext, SceneTool } from '../../../tools/support/sceneTool.ts';
import type { ToolDefinition } from '../../../tools/support/types.ts';

const OPS = ['update', 'delete', 'reimburse', 'unreimburse', 'cashback', 'delete_transfer'] as const;
type Op = typeof OPS[number];

const changeSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['op', 'version'],
  properties: {
    op: { type: 'string', enum: OPS, description: 'update replaces the bill with expense; reimburse marks the current user\'s share as paid back by a company or other third party; unreimburse removes that mark; cashback records card cashback on the current user\'s card payment; delete_transfer deletes a repayment.' },
    expense_id: text('Expense ID copied from query_expenses or get_expense; every op except delete_transfer.'),
    transfer_id: text('Repayment ID from the recent activity; only for delete_transfer.'),
    version: text('The version returned with that expense or repayment, copied unchanged.'),
    expense: { ...expenseSchema, description: 'Only for update: the complete corrected bill in the propose_expense format, keeping every field the user did not ask to change.' },
    amount: text('reimburse: the reimbursed amount when it is less than the whole share (decimal string in the bill currency); cashback: the cashback amount.'),
    currency: text('cashback only: currency of the cashback when it differs from the bill, e.g. the card\'s home currency.'),
  },
};

const instructions = `Every change to recorded expenses or repayments goes through this card; it applies only after the user confirms. Find the bills with query_expenses or get_expense first and copy each id and version unchanged; a repayment's id and version are in the recent activity. Put everything the user asked for in one call, one entry per bill and op.
update sends the complete corrected bill in the propose_expense format, copying every field the user did not mention from get_expense, except occurred_at and ends_at: omit them to keep the stored times, or give a new local time yyyy-MM-ddTHH:mm without an offset. Places cannot change here; ask the user to edit the place in the app.reimburse means a company or another third party paid the current user back; money between members is a repayment instead. It only marks the current user's own share: say that anyone else marks their share on their own device. When the company paid for the whole group and the current user paid, combine an update whose treat has the payer cover everyone with a reimburse of the payer's whole share.
If it is unclear whether money came back from a merchant refund or a company reimbursement, ask in text first.`;

export const proposeExpenseChangesDefinition: ToolDefinition = {
  name: 'propose_expense_changes',
  execution: 'either',
  label: '改账卡片',
  description: 'Create one pending card that edits, deletes, marks reimbursed or adds cashback to recorded expenses, or deletes repayments.',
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
