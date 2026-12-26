import type { ChatMode } from '../types.ts';
import { footprintPlacesTool, readFootprintTool, readFootprintWithBackfillTool } from './footprint.ts';
import { readExpensesTool } from './readExpenses.ts';
import { readFileTool } from './readFile.ts';
import { pollTool, replTool } from './repl.ts';

/** The model gets repl and poll; every scene tool, read_file, and in a ledger read_expenses and the footprint reads, is a function inside the script. */
export const codeMode: ChatMode = {
  tools: (scene, reads) => {
    const footprint = scene.some(tool => tool.definition.name === 'propose_backfill') ? readFootprintWithBackfillTool : readFootprintTool;
    return [replTool([...scene, readFileTool, ...(reads === 'ledger' ? [readExpensesTool, footprint, footprintPlacesTool] : [])]), pollTool];
  },
};
