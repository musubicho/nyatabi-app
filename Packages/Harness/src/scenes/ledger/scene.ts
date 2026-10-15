import { chatPrompt } from '../../prompts/chatBase.ts';
import { calculateTool } from '../../tools/calculate.ts';
import { getExpenseTool, queryExpensesTool } from '../../tools/expenses.ts';
import { readChatHistoryTool, searchChatHistoryTool } from '../../tools/history.ts';
import { getCurrentLocationTool } from '../../tools/location.ts';
import { searchNearbyPlacesTool } from '../../tools/nearby.ts';
import { proposeBookingTool } from '../../tools/proposeBooking.ts';
import { proposeExpenseDefinition, proposeExpenseTool } from '../../tools/proposeExpense.ts';
import { proposePlanChangesTool } from '../../tools/proposePlanChanges.ts';
import { proposePlansTool } from '../../tools/proposePlans.ts';
import { proposeRepaymentTool } from '../../tools/proposeRepayment.ts';
import { offeredTools, type SceneTool } from '../../tools/support/sceneTool.ts';
import type { ChatScene } from '../types.ts';

const scope = `Only work on the current ledger. Always give amounts with their currency. Balances use the ledger's exchange rates; never convert on your own. You cannot edit, delete or undo recorded expenses; say so plainly when asked.`;

const tripScope = `${scope}
This ledger is a trip. Dates and times in <plans> are local to the trip time zone; work out "today", "tomorrow" and "day N" from the latest <sent_at>, converted to the trip time zone, and the trip dates.`;

const ledgerTools: readonly SceneTool[] = [
  getCurrentLocationTool,
  searchNearbyPlacesTool,
  proposeExpenseTool,
  proposeRepaymentTool,
  searchChatHistoryTool, readChatHistoryTool,
  queryExpensesTool,
  getExpenseTool,
  calculateTool,
];

const tripTools: readonly SceneTool[] = [
  getCurrentLocationTool,
  searchNearbyPlacesTool,
  { ...proposeExpenseTool, definition: proposeExpenseDefinition(true) },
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
  prompt: options => chatPrompt(options.trip ? tripScope : scope, options.trip ? 'trip' : 'ledger', options, ledgerScene.tools(options)),
  tools: options => offeredTools(options.trip ? tripTools : ledgerTools, options),
};
