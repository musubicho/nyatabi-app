// Classic tools: each scene tool is a model tool, with calculate and the expense queries beside them.
// Deleting classic removes this directory and its line in ../index.ts; calculate, query_expenses and get_expense stay in src/tools for the group chat.
import { calculateTool } from '../../tools/calculate.ts';
import { getExpenseTool, queryExpensesTool } from '../../tools/expenses.ts';
import type { ChatMode } from '../types.ts';

export const classicMode: ChatMode = {
  tools: (scene, reads) => [...scene.filter(tool => !tool.codeOnly), ...(reads === 'ledger' ? [queryExpensesTool, getExpenseTool] : []), calculateTool],
};
