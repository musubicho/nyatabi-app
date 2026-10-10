import type { LedgerReader } from '../ports.ts';
import { inputObject, invalid, ReadToolError } from './readResult.ts';

export function historyArguments(operation: 'search' | 'read', args: unknown): Record<string, unknown> {
  const input = inputObject(args, operation === 'search'
    ? ['scope', 'queries', 'match', 'mode', 'from', 'to', 'role', 'limit', 'cursor']
    : ['scope', 'anchor_message_id', 'before', 'after', 'cursor']);
  for (const key of ['cursor', 'anchor_message_id']) {
    if (input[key] !== undefined && (typeof input[key] !== 'string' || !(input[key] as string).trim() || (input[key] as string).length > 200)) invalid(`Invalid ${key}.`);
  }
  if (operation === 'read' && input.cursor !== undefined) {
    if (Object.keys(input).length !== 1) invalid('Pass only cursor when continuing a read.');
    return input;
  }
  const output = { scope: 'current', ...input };
  if (!['current', 'origin'].includes(output.scope as string)) invalid('Invalid scope.');
  const integer = (key: string, fallback: number, min: number, max: number) => {
    const value = input[key] === undefined ? fallback : input[key];
    if (!Number.isInteger(value) || (value as number) < min || (value as number) > max) invalid(`Invalid ${key}.`);
    return value;
  };
  if (operation === 'read') {
    if (!input.anchor_message_id) invalid('anchor_message_id is required.');
    return { ...output, before: integer('before', 3, 0, 10), after: integer('after', 3, 0, 10) };
  }
  if (!Array.isArray(input.queries) || input.queries.length < 1 || input.queries.length > 8
    || input.queries.some(q => typeof q !== 'string' || !q.trim() || [...q].length > 200)) invalid('Supply 1–8 nonempty queries of at most 200 Unicode characters.');
  if (input.match !== undefined && !['any', 'all'].includes(input.match as string)) invalid('Invalid match.');
  if (input.mode !== undefined && !['terms', 'literal'].includes(input.mode as string)) invalid('Invalid mode.');
  if (input.role !== undefined && !['user', 'assistant'].includes(input.role as string)) invalid('Invalid role.');
  for (const key of ['from', 'to']) {
    const value = input[key];
    if (value !== undefined && (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/.test(value) || !Number.isFinite(Date.parse(value)) || !Number.isFinite(Date.parse(value.slice(0, 19) + 'Z')) || new Date(value.slice(0, 19) + 'Z').toISOString().slice(0, 19) !== value.slice(0, 19))) invalid(`Invalid ${key} timestamp.`);
  }
  if (input.from && input.to && Date.parse(input.from as string) >= Date.parse(input.to as string)) invalid('from must precede to.');
  return { ...output, match: input.match ?? 'any', mode: input.mode ?? 'terms', limit: integer('limit', 10, 1, 20) };
}

export async function chatHistory(reader: LedgerReader, runId: string, operation: 'search' | 'read', args: unknown) {
  const result = await reader.chatHistory(runId, operation, historyArguments(operation, args));
  if (result.error && typeof result.error === 'object') {
    const error = result.error as { code: string; message: string };
    throw new ReadToolError(error.code, error.message);
  }
  return result;
}
