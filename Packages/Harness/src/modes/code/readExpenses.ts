import { parseStoredDate } from '../../format.ts';
import { dateOnlyDay, expenseDetail, load, localDay } from '../../tools/expenses.ts';
import { inputObject, invalid, readResult } from '../../tools/support/readResult.ts';
import type { SceneTool, ToolContext } from '../../tools/support/sceneTool.ts';

/** The result stays inside the script, so it can be far larger than a tool result the model reads. */
const MAX_SCRIPT_RESULT_BYTES = 4 * 1024 * 1024;

function day(input: unknown, field: string): string | undefined {
  if (input === undefined) return undefined;
  if (typeof input !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(input)) invalid(`${field} must be YYYY-MM-DD.`);
  return input;
}

export async function readExpenses(args: unknown, context: ToolContext) {
  const input = inputObject(args ?? {}, ['from_date', 'before_date']);
  const from = day(input.from_date, 'from_date'), before = day(input.before_date, 'before_date');
  if (from && before && from >= before) invalid('from_date must precede before_date (exclusive).');
  const view = await load(context, false);
  const dayOf = localDay(view.timeZone);
  const read: { at: number; expense: ReturnType<typeof expenseDetail> & { local_date: string } }[] = [];
  for (const row of view.expenses) {
    const at = parseStoredDate(String(row.expense.occurredAt));
    const local = dateOnlyDay(row.expense, at) ?? dayOf(at);
    if ((from && local < from) || (before && local >= before)) continue;
    read.push({ at, expense: { ...expenseDetail(view, row), local_date: local } });
  }
  // Compare stored instants: occurred_at mixes zone offsets and date-only days, so the strings sort out of order.
  read.sort((a, b) => a.at - b.at);
  return { time_zone: view.timeZone, expenses: read.map(entry => entry.expense) };
}


export const readExpensesTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'read_expenses',
    execution: 'either',
    label: 'Read expenses',
    description: 'Every recorded expense of the current ledger, oldest first, with payments, shares, line items, place and plan; optionally only those between two dates.',
    parameters: {
      type: 'object', additionalProperties: false,
      properties: {
        from_date: { type: 'string', description: 'Inclusive YYYY-MM-DD in the ledger time zone, by when the expense occurred.' },
        before_date: { type: 'string', description: 'Exclusive YYYY-MM-DD in the ledger time zone.' },
      },
    },
    instructions: `Filter, group and sum in the script. Repayments and pending cards are not expenses. Keep currencies separate unless the user asks to convert. payments are what each member paid; shares are what each member bears, so a payer did not necessarily bear the cost. Refer to members by name.`,
  },
  run: async (args, context) => {
    const outcome = await readResult(() => readExpenses(args, context), MAX_SCRIPT_RESULT_BYTES);
    if (!('error' in outcome) || !outcome.error.includes('result_too_large')) return outcome;
    return { error: JSON.stringify({ code: 'result_too_large', message: 'More than 4 MiB of expenses. Read them in date ranges with from_date and before_date, and combine the results in the script.' }) };
  },
};