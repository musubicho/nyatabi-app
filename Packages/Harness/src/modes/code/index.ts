import type { ChatMode } from '../types.ts';
import { readExpensesTool } from './readExpenses.ts';
import { pollTool, replTool } from './repl.ts';

/** The model gets repl and poll; every scene tool, and read_expenses in a ledger, is a function inside the script. */
export const codeMode: ChatMode = {
  tools: (scene, reads) => [replTool([...scene, ...(reads === 'ledger' ? [readExpensesTool] : [])]), pollTool],
};
