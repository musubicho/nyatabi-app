import { chatPrompt, ledgerScope, tripScope } from '../../prompts/chatBase.ts';
import { appGuideTool } from '../../tools/appGuide.ts';
import { proposeActionTool } from '../../tools/proposeAction.ts';
import { proposeSettingsChangeTool } from '../../tools/proposeSettingsChange.ts';
import { runOperationTool } from '../../tools/runOperation.ts';
import { showCardTool } from '../../tools/showCard.ts';
import { askDateTool, askPeopleTool, askPlaceTool } from '../../tools/ask.ts';
import { readChatHistoryTool, searchChatHistoryTool } from '../../tools/history.ts';
import { getCurrentLocationTool } from '../../tools/location.ts';
import { searchNearbyPlacesTool } from '../../tools/nearby.ts';
import { proposeBookingTool } from '../../tools/proposeBooking.ts';
import { proposeImportTool } from '../../tools/proposeImport.ts';
import { proposeExpenseDefinition, proposeExpenseTool } from '../../tools/proposeExpense.ts';
import { proposeBackfillTool } from './tools/backfill.ts';
import { proposeExpenseChangesTool } from './tools/proposeExpenseChanges.ts';
import { proposePlanChangesTool } from '../../tools/proposePlanChanges.ts';
import { proposePlansTool } from '../../tools/proposePlans.ts';
import { proposeRepaymentTool } from '../../tools/proposeRepayment.ts';
import { offeredTools, type SceneTool } from '../../tools/support/sceneTool.ts';
import type { ChatScene } from '../types.ts';

const ledgerTools: readonly SceneTool[] = [
  getCurrentLocationTool,
  searchNearbyPlacesTool,
  askPlaceTool, askDateTool, askPeopleTool,
  proposeExpenseTool,
  proposeExpenseChangesTool,
  proposeBackfillTool,
  proposeRepaymentTool,
  searchChatHistoryTool, readChatHistoryTool,
  appGuideTool, proposeSettingsChangeTool, showCardTool, proposeActionTool, proposeImportTool, runOperationTool,
];

const tripTools: readonly SceneTool[] = [
  getCurrentLocationTool,
  searchNearbyPlacesTool,
  askPlaceTool, askDateTool, askPeopleTool,
  { ...proposeExpenseTool, definition: proposeExpenseDefinition(true) },
  proposeExpenseChangesTool,
  proposeBackfillTool,
  proposeRepaymentTool,
  searchChatHistoryTool, readChatHistoryTool,
  proposePlansTool,
  proposePlanChangesTool,
  proposeBookingTool,
  appGuideTool, proposeSettingsChangeTool, showCardTool, proposeActionTool, proposeImportTool, runOperationTool,
];

export const ledgerScene: ChatScene = {
  kind: 'ledger',
  reads: 'ledger',
  prompt: (options, tools) => chatPrompt(options.trip ? tripScope : ledgerScope, options.trip ? 'trip' : 'ledger', options, tools),
  tools: options => offeredTools(options.trip ? tripTools : ledgerTools, options),
};
