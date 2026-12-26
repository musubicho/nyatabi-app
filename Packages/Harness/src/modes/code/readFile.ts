import { inputObject, invalid, readResult } from '../../tools/support/readResult.ts';
import type { SceneTool, ToolContext } from '../../tools/support/sceneTool.ts';

/** A page stays inside the script, like read_expenses: up to 500 rows of an export can run past the model's 64 KiB. */
const MAX_SCRIPT_RESULT_BYTES = 4 * 1024 * 1024;

export async function readFile(args: unknown, context: ToolContext) {
  const input = inputObject(args, ['file', 'sheet', 'offset', 'limit']);
  if (typeof input.file !== 'string' || !input.file) invalid('file must be the file id from the attachment.');
  if (input.sheet !== undefined && typeof input.sheet !== 'string') invalid('sheet must be a sheet name.');
  for (const key of ['offset', 'limit'] as const) {
    if (input[key] !== undefined && !Number.isInteger(input[key])) invalid(`${key} must be an integer.`);
  }
  if (!context.reader.readFile) invalid('Reading files is not available on this device.');
  const result = await context.reader.readFile(context.runId, input);
  // The app answers mistakes the script can fix (an unknown sheet, a limit out of range) as { error }.
  if (typeof result.error === 'string') invalid(result.error);
  return result;
}

export const readFileTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'read_file',
    execution: 'client',
    label: 'Read file',
    description: 'Rows of one sheet of a file the user attached in this chat (CSV, TSV or xlsx), as arrays of cell text, a page at a time.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['file'],
      properties: {
        file: { type: 'string', description: 'The file id from the attachment.' },
        sheet: { type: 'string', description: 'Sheet name; the first sheet when omitted.' },
        offset: { type: 'integer', minimum: 0, description: 'Index of the first row to return; 0 is the sheet\'s first row (row 1).' },
        limit: { type: 'integer', minimum: 1, maximum: 500, description: 'Rows to return, default 200.' },
      },
    },
    instructions: 'Returns { name, sheet, sheets, total_rows, offset, rows, next_offset? }; call again from next_offset until it is absent. Cells are text as the file has them: parse amounts (separators, symbols, minus signs) and dates (Excel dates read yyyy-MM-dd or yyyy-MM-dd HH:mm) in the script. A skipped row is [] and a skipped cell "".',
  },
  run: (args, context) => readResult(() => readFile(args, context), MAX_SCRIPT_RESULT_BYTES),
};
