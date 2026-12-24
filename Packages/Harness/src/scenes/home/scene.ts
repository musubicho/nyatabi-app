import { chatPrompt } from '../../prompts/chatBase.ts';
import { askDateTool, askPlaceTool } from '../../tools/ask.ts';
import { calculateTool } from '../../tools/calculate.ts';
import { readChatHistoryTool, searchChatHistoryTool } from '../../tools/history.ts';
import { getCurrentLocationTool } from '../../tools/location.ts';
import { searchNearbyPlacesTool } from '../../tools/nearby.ts';
import { offeredTools, type SceneTool } from '../../tools/support/sceneTool.ts';
import type { ChatScene } from '../types.ts';
import { proposeLedgerTool } from './tools/proposeLedger.ts';

const scope = `This is the home-screen chat. <home> lists the active ledgers. No expenses are recorded here: when the user wants to record one, ask them to open that trip or ledger from the home screen first.`;

const tools: readonly SceneTool[] = [getCurrentLocationTool, searchNearbyPlacesTool, askPlaceTool, askDateTool, proposeLedgerTool, calculateTool, searchChatHistoryTool, readChatHistoryTool];

export const homeScene: ChatScene = {
  kind: 'home',
  prompt: options => chatPrompt(scope, 'ledger', options, homeScene.tools(options)),
  tools: options => offeredTools(tools, options),
};
