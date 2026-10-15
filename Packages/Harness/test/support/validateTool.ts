import { cardTools } from '../../src/tools/definitions/index.ts';
import { validateCard } from '../../src/tools/support/card.ts';
import type { ValidationContext } from '../../src/tools/support/sceneTool.ts';

export const validateTool = (name: string, args: unknown, context: ValidationContext) =>
  validateCard(cardTools.find(tool => tool.definition.name === name), args, context);
