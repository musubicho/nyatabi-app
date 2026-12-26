import { chatPrompt } from '../../prompts/chatBase.ts';
import { appGuideTool } from '../../tools/appGuide.ts';
import { openScreenTool } from '../../tools/openScreen.ts';
import { proposeActionTool } from '../../tools/proposeAction.ts';
import { proposeImportTool } from '../../tools/proposeImport.ts';
import { proposeSettingsChangeTool } from '../../tools/proposeSettingsChange.ts';
import { askDateTool, askPlaceTool } from '../../tools/ask.ts';
import { readChatHistoryTool, searchChatHistoryTool } from '../../tools/history.ts';
import { getCurrentLocationTool } from '../../tools/location.ts';
import { searchNearbyPlacesTool } from '../../tools/nearby.ts';
import { offeredTools, type SceneTool } from '../../tools/support/sceneTool.ts';
import type { ChatScene } from '../types.ts';
import { proposeLedgerTool } from './tools/proposeLedger.ts';

const scope = `This is the home-screen chat. <home> lists the active ledgers. No expenses are recorded here: when the user wants to record one, ask them to open that trip or ledger from the home screen first. An attached file is the exception: propose_import brings its rows into a new or named ledger.`;

const tools: readonly SceneTool[] = [getCurrentLocationTool, searchNearbyPlacesTool, askPlaceTool, askDateTool, proposeLedgerTool, searchChatHistoryTool, readChatHistoryTool, appGuideTool, openScreenTool, proposeSettingsChangeTool, proposeActionTool, proposeImportTool];

export const homeScene: ChatScene = {
  kind: 'home',
  reads: 'home',
  prompt: (options, tools) => chatPrompt(scope, 'ledger', options, tools),
  tools: options => offeredTools(tools, options),
};
