import { CATEGORY_IDS } from '../../ledger/context.ts';
import type { ToolDefinition } from './types.ts';

const id = { type: 'string', pattern: '^[1-9][0-9]{0,18}$' };
const ids = { type: 'array', minItems: 1, maxItems: 50, items: id };

export const queryExpensesDefinition: ToolDefinition = {
  name: 'query_expenses',
  execution: 'either',
  label: 'Search expenses',
  description: 'Search recorded expenses in the current ledger, or summarize all matches by currency, day or category.',
  parameters: {
    type: 'object', additionalProperties: false, required: ['view'],
    properties: {
      view: { type: 'string', enum: ['list', 'summary'] },
      filter: {
        type: 'object', additionalProperties: false,
        properties: {
          from_date: { type: 'string', description: 'Inclusive YYYY-MM-DD in the ledger time zone, based on when the expense occurred.' },
          before_date: { type: 'string', description: 'Exclusive YYYY-MM-DD in the ledger time zone.' },
          category_ids: { type: 'array', minItems: 1, maxItems: 50, items: { type: 'string', enum: CATEGORY_IDS } },
          uncategorized: { type: 'boolean', description: 'True selects only uncategorized expenses; cannot combine with category_ids.' },
          payer_ids: { ...ids, description: 'Expenses with a payment by any of these participant IDs. Does not change the measured amount.' },
          merchant: { type: 'string', maxLength: 200, description: 'Case-insensitive merchant substring.' },
        },
      },
      measure: {
        type: 'object', additionalProperties: false, required: ['kind'],
        properties: {
          kind: { type: 'string', enum: ['expense_total', 'paid', 'borne'], description: 'Default expense_total. paid sums actual payments; borne sums final shares, including zero shares.' },
          participant_id: { ...id, description: 'Member ID for paid or borne; omit for expense_total.' },
        },
      },
      group_by: { type: 'string', enum: ['day', 'category'], description: 'Only for summary. Totals always keep currencies separate.' },
      limit: { type: 'integer', minimum: 1, maximum: 50, description: 'Only for list; default 20.' },
      cursor: { type: 'string', maxLength: 4096, description: 'Only for list; copy next_cursor and repeat the same filter/measure.' },
    },
  },
  instructions: `Use for history and statistics beyond the recent 20 activities. Results include recorded expenses; repayments and pending cards are excluded. Summary covers all matches. Dates refer to expense occurrence in the ledger time zone, not the stay dates.
Copy participant IDs from <participant_refs> or tool results. Distinguish bill totals, payments and borne shares; clarify ambiguous personal-spending requests. payer_ids filters bills while measure chooses the amount. Keep currencies separate. On data_changed, restart the query without a cursor.`,
};

export const getExpenseDefinition: ToolDefinition = {
  name: 'get_expense',
  execution: 'either',
  label: 'Read expense details',
  description: 'Read an expense’s items, payments and calculated shares.',
  parameters: {
    type: 'object', additionalProperties: false, required: ['expense_id'],
    properties: {
      expense_id: { ...id, description: 'Copy the expense ID from the recent expense context or query_expenses.' },
      expected_snapshot: { type: 'string', description: 'When following up on query_expenses, copy its snapshot to detect changed data.' },
    },
  },
  instructions: 'Use to explain a bill or split. Find an uncertain bill with query_expenses first and pass its snapshot; query again on data_changed. Explain returned shares using the participants and split rules.',
};
