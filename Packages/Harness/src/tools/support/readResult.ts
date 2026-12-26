import type { ToolOutcome } from '../../ports.ts';

export class ReadToolError extends Error {
  readonly code: string;
  readonly position?: number;

  constructor(code: string, message: string, position?: number) {
    super(message);
    this.code = code;
    this.position = position;
  }
}

export function invalid(message: string): never {
  throw new ReadToolError('invalid_arguments', message);
}

export function inputObject(value: unknown, keys: readonly string[]): Record<string, unknown> {
  if (!value || typeof value !== 'object' || Array.isArray(value)) invalid('Expected an object.');
  const object = value as Record<string, unknown>;
  if (Object.keys(object).some(key => !keys.includes(key))) invalid('Unknown argument.');
  return object;
}

// Also works in bare JavaScriptCore, without a host TextEncoder call for every row.
export function utf8(text: string): Uint8Array {
  const bytes: number[] = [];
  for (const char of text) {
    let c = char.codePointAt(0)!;
    if (c >= 0xd800 && c <= 0xdfff) c = 0xfffd;
    if (c < 0x80) bytes.push(c);
    else if (c < 0x800) bytes.push(0xc0 | (c >> 6), 0x80 | (c & 63));
    else if (c < 0x10000) bytes.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
    else bytes.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
  }
  return new Uint8Array(bytes);
}

export const MAX_RESULT_BYTES = 64 * 1024;

export function resultText(value: unknown, limit = MAX_RESULT_BYTES): string {
  const text = JSON.stringify(value);
  // A UTF-8 character takes at most 3 bytes per UTF-16 unit, so short text needs no count.
  if (text.length * 3 > limit && utf8(text).length > limit) {
    throw new ReadToolError('result_too_large', `The result exceeds ${Math.round(limit / 1024)} KiB. Narrow the query.`);
  }
  return text;
}

/** Only user-correctable errors become tool results. Host/sync/storage failures propagate. */
export async function readResult(run: () => unknown | Promise<unknown>, limit = MAX_RESULT_BYTES): Promise<ToolOutcome> {
  try {
    return { text: resultText(await run(), limit) };
  } catch (error) {
    if (!(error instanceof ReadToolError)) throw error;
    return { error: JSON.stringify({ code: error.code, message: error.message, position: error.position }) };
  }
}
