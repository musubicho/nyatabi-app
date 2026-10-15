import type { ChatKind } from '../../prompts/chat.ts';
import type { SceneTool } from '../support/sceneTool.ts';
import type { ToolDefinition } from '../support/types.ts';
import { getCurrentLocationTool } from '../location.ts';
import { searchNearbyPlacesTool } from '../nearby.ts';
import { proposeLedgerDefinition, proposeLedgerTool } from '../../scenes/home/tools/proposeLedger.ts';
import { proposeBookingDefinition, proposeBookingTool } from '../proposeBooking.ts';
import { proposeExpenseDefinition, proposeExpenseTool } from '../proposeExpense.ts';
import { proposePlanChangesDefinition, proposePlanChangesTool } from '../proposePlanChanges.ts';
import { proposePlansDefinition, proposePlansTool } from '../proposePlans.ts';
import { proposeRepaymentDefinition, proposeRepaymentTool } from '../proposeRepayment.ts';
import { readChatHistoryTool, searchChatHistoryTool } from '../history.ts';
import { calculateTool } from '../calculate.ts';
import { getExpenseTool, queryExpensesTool } from '../expenses.ts';

export type { ToolDefinition } from '../support/types.ts';
export { planSchema } from '../support/planSchema.ts';
export { bookingSchema, proposeBookingDefinition } from '../proposeBooking.ts';
export { expenseSchema, tripExpenseSchema, proposeExpenseDefinition } from '../proposeExpense.ts';
export { ledgerSchema, proposeLedgerSchema, proposeLedgerDefinition } from '../../scenes/home/tools/proposeLedger.ts';
export { PLAN_CHANGE_ACTIONS, planChangesSchema, proposePlanChangesDefinition } from '../proposePlanChanges.ts';
export { plansSchema, proposePlansDefinition } from '../proposePlans.ts';
export { repaymentSchema, proposeRepaymentDefinition } from '../proposeRepayment.ts';
export { webSearchInstructions } from '../webSearch.ts';

export const cardTools: readonly SceneTool[] = [proposeExpenseTool, proposeRepaymentTool, proposeLedgerTool, proposePlansTool, proposePlanChangesTool, proposeBookingTool];

export const sharedTools: readonly SceneTool[] = [getCurrentLocationTool, searchNearbyPlacesTool, searchChatHistoryTool, readChatHistoryTool, queryExpensesTool, getExpenseTool, calculateTool];

const definitionsByKind: Record<ChatKind, readonly ToolDefinition[]> = {
  home: [getCurrentLocationTool.definition, searchNearbyPlacesTool.definition, proposeLedgerDefinition, calculateTool.definition, searchChatHistoryTool.definition, readChatHistoryTool.definition],
  ledger: [
    getCurrentLocationTool.definition,
    searchNearbyPlacesTool.definition,
    proposeExpenseDefinition(),
    proposeRepaymentDefinition,
    searchChatHistoryTool.definition, readChatHistoryTool.definition,
    queryExpensesTool.definition,
    getExpenseTool.definition,
    calculateTool.definition,
  ],
  trip: [
    getCurrentLocationTool.definition,
    searchNearbyPlacesTool.definition,
    proposeExpenseDefinition(true),
    proposeRepaymentDefinition,
    searchChatHistoryTool.definition, readChatHistoryTool.definition,
    proposePlansDefinition,
    proposePlanChangesDefinition,
    proposeBookingDefinition,
    queryExpensesTool.definition,
    getExpenseTool.definition,
    calculateTool.definition,
  ],
};

export function toolDefinitions(kind: ChatKind, _reference = true, readOnly = false, cloudEnabled = false): ToolDefinition[] {
  return definitionsByKind[kind].filter(tool => (!readOnly || ['get_current_location', 'search_nearby_places', 'query_expenses', 'get_expense', 'calculate', 'search_chat_history', 'read_chat_history'].includes(tool.name))
    && (cloudEnabled || tool.execution !== 'server'));
}
