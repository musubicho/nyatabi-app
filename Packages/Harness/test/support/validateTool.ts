import { proposeLedgerTool } from '../../src/scenes/home/tools/proposeLedger.ts';
import { proposeBookingTool } from '../../src/tools/proposeBooking.ts';
import { proposeExpenseTool } from '../../src/tools/proposeExpense.ts';
import { proposePlanChangesTool } from '../../src/tools/proposePlanChanges.ts';
import { proposePlansTool } from '../../src/tools/proposePlans.ts';
import { proposeRepaymentTool } from '../../src/tools/proposeRepayment.ts';
import { validateCard } from '../../src/tools/support/card.ts';
import type { ValidationContext } from '../../src/tools/support/sceneTool.ts';

const cardTools = [proposeExpenseTool, proposeRepaymentTool, proposeLedgerTool, proposePlansTool, proposePlanChangesTool, proposeBookingTool];

export const validateTool = (name: string, args: unknown, context: ValidationContext) =>
  validateCard(cardTools.find(tool => tool.definition.name === name), args, context);
