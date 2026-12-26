import { type JsonObject, type TSchema, validateToolArguments } from '@earendil-works/pi-ai';
import { fail } from './parse.ts';

export const text = (description: string) => ({ type: 'string', description });
export const names = (description: string) => ({ type: 'array', description, items: { type: 'string' } });

/** Fields that take another tool's fields (see checkFields): that tool and the schema they are checked against, for code mode's declarations. */
export const linkedFields = new WeakMap<object, { like: string; checked: object }>();
export function takesFields(like: string, checked: object, description: string): { type: 'object'; description: string } {
  const schema = { type: 'object' as const, description };
  linkedFields.set(schema, { like, checked });
  return schema;
}

/**
 * A field whose schema only says it takes another tool's fields (a booking's payment, an expense update), so that schema is not
 * sent twice: the value is checked against it here and refused with the same problems the model would get at the top level.
 */
export function checkFields(value: unknown, schema: object, field: string, like: string): void {
  try {
    validateToolArguments({ name: like, description: '', parameters: schema as TSchema }, { type: 'toolCall', id: field, name: like, arguments: value as JsonObject });
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    const problems = message.split('\n\nReceived arguments')[0].split('\n').slice(1)
      .map(line => line.trim().replace(/^- /, '').replace(/: schema is false$/, ': not a field').replace(/^root: /, '')).filter(Boolean);
    fail(`${field} takes the ${like} fields: ${problems.join('; ')}.`);
  }
}
