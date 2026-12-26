type Schema = {
  type?: string | string[]; enum?: unknown[]; items?: Schema; properties?: Record<string, Schema>; required?: string[];
  additionalProperties?: boolean; oneOf?: Schema[];
};

const kind = (value: unknown) => value === null ? 'null' : Array.isArray(value) ? 'array'
  : typeof value === 'number' ? (Number.isInteger(value) ? 'integer' : 'number') : typeof value;

/** Problems where value does not match a returns schema; objects reject keys the schema does not list. */
export function schemaProblems(value: unknown, schema: Schema, path = '$'): string[] {
  if (schema.oneOf) {
    const each = schema.oneOf.map(option => schemaProblems(value, option, path));
    return each.some(problems => !problems.length) ? [] : [`${path}: matches no oneOf option (${each.map(p => p[0]).join('; ')})`];
  }
  if (schema.enum && !schema.enum.includes(value)) return [`${path}: ${JSON.stringify(value)} not in enum`];
  const types = schema.type === undefined ? [] : [schema.type].flat();
  const actual = kind(value);
  if (types.length && !types.includes(actual) && !(actual === 'integer' && types.includes('number'))) return [`${path}: expected ${types.join('|')}, got ${actual}`];
  if (actual === 'array' && schema.items) return (value as unknown[]).flatMap((item, index) => schemaProblems(item, schema.items!, `${path}[${index}]`));
  if (actual === 'object' && schema.properties) {
    const object = value as Record<string, unknown>;
    const missing = (schema.required ?? []).filter(key => !(key in object)).map(key => `${path}.${key}: missing`);
    const extra = schema.additionalProperties === true ? [] : Object.keys(object).filter(key => !(key in schema.properties!)).map(key => `${path}.${key}: not in schema`);
    const nested = Object.entries(object).filter(([key]) => key in schema.properties!)
      .flatMap(([key, item]) => schemaProblems(item, schema.properties![key], `${path}.${key}`));
    return [...missing, ...extra, ...nested];
  }
  return [];
}