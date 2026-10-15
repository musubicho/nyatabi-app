import { freshPosition } from '../../context/location.ts';
import { chatPrompt, tripScope } from '../../prompts/chatBase.ts';
import { calculateTool } from '../../tools/calculate.ts';
import { getExpenseTool, queryExpensesTool } from '../../tools/expenses.ts';
import { searchNearbyPlacesTool } from '../../tools/nearby.ts';
import { proposeBookingTool } from '../../tools/proposeBooking.ts';
import { proposeExpenseDefinition, proposeExpenseTool } from '../../tools/proposeExpense.ts';
import { proposePlanChangesTool } from '../../tools/proposePlanChanges.ts';
import { proposePlansTool } from '../../tools/proposePlans.ts';
import { proposeRepaymentTool } from '../../tools/proposeRepayment.ts';
import { offeredTools, type SceneTool } from '../../tools/support/sceneTool.ts';
import type { ChatScene } from '../types.ts';

const groupScope = `${tripScope}
This is the trip's group chat, shared by several members, and everyone in it reads your replies. Member messages arrive as "<name> (<local time>): <text>"; your own earlier replies are the assistant messages.
The latest message called you. <current_user> sent it and is the one asking: answer only what that message asks. Earlier messages are background; do not answer or act on them unless the latest message asks you to.
Keep replies short, usually one or two messages. Refer to people by their member names, never by a "you" that could mean someone else. Only <current_user> can confirm the proposal cards you create.`;

const nearbyInstructions = searchNearbyPlacesTool.definition.instructions!.split('\n').slice(1).join('\n');

const groupNearbyTool: SceneTool = {
  ...searchNearbyPlacesTool,
  definition: {
    ...searchNearbyPlacesTool.definition,
    execution: 'server',
    description: 'Search places within 1 km (straight line) of the location the person asking is sharing.',
    instructions: `Use for places near the person asking. It needs a fresh <user_location>, the location they share in the app; without one, ask them which area to search. For a named area or a destination elsewhere, do not use it.
${nearbyInstructions}`,
  },
  run: (args, context) => {
    if (!context.location || !freshPosition(context.location, Date.now())) {
      return Promise.resolve({ error: 'No fresh location from the person asking. Ask them which area to search.' });
    }
    return searchNearbyPlacesTool.run!(args, context);
  },
};

const tools: readonly SceneTool[] = [
  groupNearbyTool,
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
