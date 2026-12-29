import { chatPrompt } from '../../prompts/chatBase.ts';
import { appGuideTool } from '../../tools/appGuide.ts';
import { proposeActionTool } from '../../tools/proposeAction.ts';
import { proposeExpenseDefinition, proposeExpenseTool } from '../../tools/proposeExpense.ts';
import { proposeImportTool } from '../../tools/proposeImport.ts';
import { proposeSettingsChangeTool } from '../../tools/proposeSettingsChange.ts';
import { runOperationTool } from '../../tools/runOperation.ts';
import { showCardTool } from '../../tools/showCard.ts';
import { askDateTool, askPlaceTool } from '../../tools/ask.ts';
import { readChatHistoryTool, searchChatHistoryTool } from '../../tools/history.ts';
import { getCurrentLocationTool } from '../../tools/location.ts';
import { searchNearbyPlacesTool } from '../../tools/nearby.ts';
import { text } from '../../tools/support/schema.ts';
import { offeredTools, type SceneTool } from '../../tools/support/sceneTool.ts';
import type { ToolDefinition } from '../../tools/support/types.ts';
import type { ChatScene } from '../types.ts';
import { proposeLedgerTool } from './tools/proposeLedger.ts';

const scope = `This is the home-screen chat. <home> lists the active ledgers. An expense is recorded into one of them with propose_expense; with no active ledger, offer to start one first. An attached file comes in with propose_import, into a new or named ledger.`;

const homeExpenseInstructions = `Set ledger to the ledger in <home> the expense belongs to: the one the user names, else the trip whose dates include the expense date, else ask. Payer and people must be that ledger's members; the user can switch the ledger on the card. The user reads your reply before tapping Record, and nothing is saved until then: word the ledger as where the card will save it ("tap Record to save it to Kyoto"), never as where it already is ("recorded in Kyoto", "put it in Kyoto").`;

// From home the card names its ledger; it has no plans to link, as no trip's plans are in context here.
function homeExpenseDefinition(): ToolDefinition {
  const base = proposeExpenseDefinition();
  const parameters = base.parameters as { required: string[]; properties: Record<string, unknown> };
  return {
    ...base,
    parameters: { ...parameters, required: [...parameters.required, 'ledger'], properties: { ...parameters.properties, ledger: text('Name of the ongoing ledger in <home>.') } },
    instructions: `${base.instructions}\n${homeExpenseInstructions}`,
  };
}

const tools: readonly SceneTool[] = [getCurrentLocationTool, searchNearbyPlacesTool, askPlaceTool, askDateTool, proposeLedgerTool,
  { ...proposeExpenseTool, definition: homeExpenseDefinition() },
  searchChatHistoryTool, readChatHistoryTool, appGuideTool, proposeSettingsChangeTool, showCardTool, proposeActionTool, proposeImportTool, runOperationTool];

export const homeScene: ChatScene = {
  kind: 'home',
  reads: 'home',
  prompt: (options, tools) => chatPrompt(scope, 'ledger', options, tools),
  tools: options => offeredTools(tools, options),
};
