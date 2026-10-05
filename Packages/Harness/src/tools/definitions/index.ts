import type { ChatKind } from '../../prompts/chat.ts';
import type { ToolDefinition } from './types.ts';
import { getCurrentLocationDefinition } from './getCurrentLocation.ts';
import { proposeBookingDefinition } from './proposeBooking.ts';
import { proposeExpenseDefinition } from './proposeExpense.ts';
import { proposeLedgerDefinition } from './proposeLedger.ts';
import { proposePlanChangesDefinition } from './proposePlanChanges.ts';
import { proposePlansDefinition } from './proposePlans.ts';
import { proposeRepaymentDefinition } from './proposeRepayment.ts';
import { readReferenceConversationDefinition } from './readReferenceConversation.ts';
import { calculateDefinition } from './calculate.ts';
import { queryExpensesDefinition, getExpenseDefinition } from './queryExpenses.ts';

export type { ToolDefinition } from './types.ts';
export { getCurrentLocationDefinition } from './getCurrentLocation.ts';
export { planSchema } from './planSchema.ts';
export { bookingSchema, proposeBookingDefinition } from './proposeBooking.ts';
export { expenseSchema, tripExpenseSchema, proposeExpenseDefinition } from './proposeExpense.ts';
export { ledgerSchema, proposeLedgerSchema, proposeLedgerDefinition } from './proposeLedger.ts';
export { PLAN_CHANGE_ACTIONS, planChangesSchema, proposePlanChangesDefinition } from './proposePlanChanges.ts';
export { plansSchema, proposePlansDefinition } from './proposePlans.ts';
export { repaymentSchema, proposeRepaymentDefinition } from './proposeRepayment.ts';
export { readReferenceConversationDefinition } from './readReferenceConversation.ts';
export { webSearchInstructions } from './webSearch.ts';

const definitionsByKind: Record<ChatKind, readonly ToolDefinition[]> = {
  home: [getCurrentLocationDefinition, proposeLedgerDefinition, calculateDefinition],
  ledger: [
    getCurrentLocationDefinition,
    proposeExpenseDefinition(),
    proposeRepaymentDefinition,
    readReferenceConversationDefinition,
    queryExpensesDefinition,
    getExpenseDefinition,
    calculateDefinition,
  ],
  trip: [
    getCurrentLocationDefinition,
    proposeExpenseDefinition(true),
    proposeRepaymentDefinition,
    readReferenceConversationDefinition,
    proposePlansDefinition,
    proposePlanChangesDefinition,
    proposeBookingDefinition,
    queryExpensesDefinition,
    getExpenseDefinition,
    calculateDefinition,
  ],
};

export function toolDefinitions(kind: ChatKind, reference = true, readOnly = false): ToolDefinition[] {
  return definitionsByKind[kind].filter(tool => (!readOnly || ['query_expenses', 'get_expense', 'calculate', 'read_reference_conversation'].includes(tool.name))
    && (reference || tool.name !== readReferenceConversationDefinition.name));
}
