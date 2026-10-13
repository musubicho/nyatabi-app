import type { ChatKind } from '../../prompts/chat.ts';
import type { ToolDefinition } from './types.ts';
import { getCurrentLocationDefinition } from './getCurrentLocation.ts';
import { searchNearbyPlacesDefinition } from './searchNearbyPlaces.ts';
import { proposeBookingDefinition } from './proposeBooking.ts';
import { proposeExpenseDefinition } from './proposeExpense.ts';
import { proposeLedgerDefinition } from './proposeLedger.ts';
import { proposePlanChangesDefinition } from './proposePlanChanges.ts';
import { proposePlansDefinition } from './proposePlans.ts';
import { proposeRepaymentDefinition } from './proposeRepayment.ts';
import { searchChatHistoryDefinition, readChatHistoryDefinition } from './chatHistory.ts';
import { calculateDefinition } from './calculate.ts';
import { queryExpensesDefinition, getExpenseDefinition } from './queryExpenses.ts';

export type { ToolDefinition } from './types.ts';
export { getCurrentLocationDefinition } from './getCurrentLocation.ts';
export { searchNearbyPlacesDefinition } from './searchNearbyPlaces.ts';
export { planSchema } from './planSchema.ts';
export { bookingSchema, proposeBookingDefinition } from './proposeBooking.ts';
export { expenseSchema, tripExpenseSchema, proposeExpenseDefinition } from './proposeExpense.ts';
export { ledgerSchema, proposeLedgerSchema, proposeLedgerDefinition } from './proposeLedger.ts';
export { PLAN_CHANGE_ACTIONS, planChangesSchema, proposePlanChangesDefinition } from './proposePlanChanges.ts';
export { plansSchema, proposePlansDefinition } from './proposePlans.ts';
export { repaymentSchema, proposeRepaymentDefinition } from './proposeRepayment.ts';
export { searchChatHistoryDefinition, readChatHistoryDefinition } from './chatHistory.ts';
export { webSearchInstructions } from './webSearch.ts';

const definitionsByKind: Record<ChatKind, readonly ToolDefinition[]> = {
  home: [getCurrentLocationDefinition, searchNearbyPlacesDefinition, proposeLedgerDefinition, calculateDefinition, searchChatHistoryDefinition, readChatHistoryDefinition],
  ledger: [
    getCurrentLocationDefinition,
    searchNearbyPlacesDefinition,
    proposeExpenseDefinition(),
    proposeRepaymentDefinition,
    searchChatHistoryDefinition, readChatHistoryDefinition,
    queryExpensesDefinition,
    getExpenseDefinition,
    calculateDefinition,
  ],
  trip: [
    getCurrentLocationDefinition,
    searchNearbyPlacesDefinition,
    proposeExpenseDefinition(true),
    proposeRepaymentDefinition,
    searchChatHistoryDefinition, readChatHistoryDefinition,
    proposePlansDefinition,
    proposePlanChangesDefinition,
    proposeBookingDefinition,
    queryExpensesDefinition,
    getExpenseDefinition,
    calculateDefinition,
  ],
};

export function toolDefinitions(kind: ChatKind, _reference = true, readOnly = false, cloudEnabled = false): ToolDefinition[] {
  return definitionsByKind[kind].filter(tool => (!readOnly || ['get_current_location', 'search_nearby_places', 'query_expenses', 'get_expense', 'calculate', 'search_chat_history', 'read_chat_history'].includes(tool.name))
    && (cloudEnabled || tool.execution !== 'server'));
}
