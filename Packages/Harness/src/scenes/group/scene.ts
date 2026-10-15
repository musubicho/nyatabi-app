import { chatPrompt, tripScope } from '../../prompts/chatBase.ts';
import { calculateTool } from '../../tools/calculate.ts';
import { getExpenseTool, queryExpensesTool } from '../../tools/expenses.ts';
import { proposeBookingTool } from '../../tools/proposeBooking.ts';
import { proposeExpenseDefinition, proposeExpenseTool } from '../../tools/proposeExpense.ts';
import { proposePlanChangesTool } from '../../tools/proposePlanChanges.ts';
import { proposePlansTool } from '../../tools/proposePlans.ts';
import { proposeRepaymentTool } from '../../tools/proposeRepayment.ts';
import { offeredTools, type SceneTool } from '../../tools/support/sceneTool.ts';
import type { ChatScene } from '../types.ts';

const groupScope = `${tripScope}
This is the trip's group chat, shared by several members, and everyone in it reads your replies. Member messages arrive as "<name> (<local time>): <text>"; your own earlier replies are the assistant messages. Cards you created earlier are not in those messages: <cards> lists them with their state and who asked. Never write a card out as text; only a tool creates one.
The latest message called you. <current_user> sent it and is the one asking: answer only what that message asks. Earlier messages are background; do not answer or act on them unless the latest message asks you to.
Keep replies short, usually one or two messages. Refer to people by their member names, never by a "you" that could mean someone else. Only <current_user> can confirm the proposal cards you create.
You cannot search places near anyone here. For a nearby request, use web search when you have it, or ask which area and what they want.`;

const tools: readonly SceneTool[] = [
  { ...proposeExpenseTool, definition: proposeExpenseDefinition(true) },
  proposeRepaymentTool,
  proposePlansTool,
  proposePlanChangesTool,
  proposeBookingTool,
  queryExpensesTool,
  getExpenseTool,
  calculateTool,
];

export const groupScene: ChatScene = {
  kind: 'group',
  memory: 'participants',
  prompt: options => chatPrompt(groupScope, 'trip', options, groupScene.tools(options)),
  tools: options => offeredTools(tools, options),
};
