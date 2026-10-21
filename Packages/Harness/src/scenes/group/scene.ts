import { chatPrompt, tripScope } from '../../prompts/chatBase.ts';
import { calculateTool } from '../../tools/calculate.ts';
import { getExpenseTool, queryExpensesTool } from '../../tools/expenses.ts';
import { proposeBookingTool } from '../../tools/proposeBooking.ts';
import { proposeExpenseDefinition, proposeExpenseTool, tripExpenseSchema } from '../../tools/proposeExpense.ts';
import { proposePlanChangesTool } from '../../tools/proposePlanChanges.ts';
import { proposePlansTool } from '../../tools/proposePlans.ts';
import { proposeRepaymentTool } from '../../tools/proposeRepayment.ts';
import { text } from '../../tools/support/schema.ts';
import { offeredTools, type SceneTool } from '../../tools/support/sceneTool.ts';
import type { ToolDefinition } from '../../tools/support/types.ts';
import type { ChatScene } from '../types.ts';
import { findBackupPlacesTool } from './tools/backup.ts';
import { addPollPlacesTool, findPollPlacesTool, proposePollTool } from './tools/poll.ts';

const groupScope = `${tripScope}
This is the trip's group chat, shared by several members, and everyone in it reads your replies. Member messages arrive as "<name> (<local time>): <text>"; your own earlier replies are the assistant messages. Cards you created earlier are not in those messages: <cards> lists them with their state and who asked. Never write a card out as text; only a tool creates one.
The latest message called you. <current_user> sent it and is the one asking: answer only what that message asks. Earlier messages are background; do not answer or act on them unless the latest message asks you to.
Keep replies short, usually one or two messages. Refer to people by their member names, never by a "you" that could mean someone else. Only <current_user> can confirm the proposal cards you create.
When members cannot decide where to eat or what to do together, or someone asks for a poll, post one with propose_poll. For places, call find_poll_places once and put 2 to 4 of its places into the poll by placeId; if it finds none, has no location or needs Pro, use 2 to 4 short text options instead. When asked to add places to an existing poll, call find_poll_places, then add_poll_places. Never write place names, ratings, opening hours or addresses in your text: the card shows them. One short line with a poll is enough, and you never vote.
When asked to find a backup for a plan (an indoor one for rain, say), call find_backup_places once with that plan, then offer one or two places with propose_plan_changes add_alternative.
For other nearby requests, use web search when you have it, or ask which area and what they want.`;

const fromPollInstructions = `When the bill is for a meal a closed poll in the chat decided, set fromPoll to that poll's id and its winning option, and split it among the people who voted for the winner unless told otherwise. If the winner is a place option, write a generic merchant such as "Dinner" or the kind of food, never the place name.`;

function groupExpenseDefinition(): ToolDefinition {
  const base = proposeExpenseDefinition(true);
  const fromPoll = {
    type: 'object',
    additionalProperties: false,
    required: ['messageId', 'optionId'],
    description: 'The closed poll this meal came from.',
    properties: { messageId: text('The poll id from its [Poll <id>, closed] line.'), optionId: text('The winning option id, e.g. "o1".') },
  };
  return { ...base, parameters: { ...tripExpenseSchema, properties: { ...tripExpenseSchema.properties, fromPoll } }, instructions: `${base.instructions}\n${fromPollInstructions}` };
}

const tools: readonly SceneTool[] = [
  { ...proposeExpenseTool, definition: groupExpenseDefinition() },
  proposeRepaymentTool,
  proposePlansTool,
  proposePlanChangesTool,
  proposeBookingTool,
  queryExpensesTool,
  getExpenseTool,
  calculateTool,
  findPollPlacesTool,
  proposePollTool,
  addPollPlacesTool,
  findBackupPlacesTool,
];

export const groupScene: ChatScene = {
  kind: 'group',
  memory: 'participants',
  prompt: options => chatPrompt(groupScope, 'trip', options, groupScene.tools(options)),
  tools: options => offeredTools(tools, options),
};
