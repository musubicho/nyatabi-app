import { chatPrompt, ledgerScope, tripScope } from '../../prompts/chatBase.ts';
import { askDateTool, askPeopleTool, askPlaceTool } from '../../tools/ask.ts';
import { calculateTool } from '../../tools/calculate.ts';
import { getExpenseTool, queryExpensesTool } from '../../tools/expenses.ts';
import { readChatHistoryTool, searchChatHistoryTool } from '../../tools/history.ts';
import { getCurrentLocationTool } from '../../tools/location.ts';
import { searchNearbyPlacesTool } from '../../tools/nearby.ts';
import { proposeBookingTool } from '../../tools/proposeBooking.ts';
import { proposeExpenseDefinition, proposeExpenseTool } from '../../tools/proposeExpense.ts';
import { proposeBackfillTool } from './tools/backfill.ts';
import { recallFootprintTool } from './tools/footprint.ts';
import { proposeExpenseChangesTool } from './tools/proposeExpenseChanges.ts';
import { proposePlanChangesTool } from '../../tools/proposePlanChanges.ts';
import { proposePlansTool } from '../../tools/proposePlans.ts';
import { proposeRepaymentTool } from '../../tools/proposeRepayment.ts';
import { offeredTools, type SceneTool } from '../../tools/support/sceneTool.ts';
import type { ChatScene } from '../types.ts';

const ledgerTools: readonly SceneTool[] = [
  getCurrentLocationTool,
  searchNearbyPlacesTool,
  recallFootprintTool,
  askPlaceTool, askDateTool, askPeopleTool,
  proposeExpenseTool,
  proposeExpenseChangesTool,
  proposeBackfillTool,
  proposeRepaymentTool,
  searchChatHistoryTool, readChatHistoryTool,
  queryExpensesTool,
  getExpenseTool,
  calculateTool,
];

const tripTools: readonly SceneTool[] = [
  getCurrentLocationTool,
  searchNearbyPlacesTool,
  recallFootprintTool,
  askPlaceTool, askDateTool, askPeopleTool,
  { ...proposeExpenseTool, definition: proposeExpenseDefinition(true) },
  proposeExpenseChangesTool,
  proposeBackfillTool,
  proposeRepaymentTool,
  searchChatHistoryTool, readChatHistoryTool,
  proposePlansTool,
  proposePlanChangesTool,
  proposeBookingTool,
  queryExpensesTool,
  getExpenseTool,
  calculateTool,
];

export const ledgerScene: ChatScene = {
  kind: 'ledger',
  prompt: options => chatPrompt(options.trip ? tripScope : ledgerScope, options.trip ? 'trip' : 'ledger', options, ledgerScene.tools(options)),
  tools: options => offeredTools(options.trip ? tripTools : ledgerTools, options),
};
