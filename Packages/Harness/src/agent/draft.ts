import type { SceneTool } from '../tools/support/sceneTool.ts';

export interface JsonSchema {
  type?: string;
  properties?: Record<string, JsonSchema>;
  required?: readonly string[];
  items?: JsonSchema;
  enum?: readonly unknown[];
  minItems?: number;
  maxItems?: number;
}

const DATE_KEYS = new Set(['startsOn', 'endsOn', 'checkIn', 'checkOut']);

// Streaming cuts strings mid-token; a card must never show "2026-1" or "09:" as a real date or time.
function settled(key: string, value: string) {
  if (/(Date|date)$/.test(key) || DATE_KEYS.has(key)) return /^\d{4}-\d{2}-\d{2}$/.test(value);
  if (/(Time|time)$/.test(key)) return /^\d{2}:\d{2}$/.test(value);
  if (key.endsWith('_at')) return /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(value);
  return true;
}

function prune(schema: JsonSchema, value: unknown, key?: string): unknown {
  switch (schema.type) {
    case 'object': {
      if (!value || typeof value !== 'object' || Array.isArray(value)) return undefined;
      const result: Record<string, unknown> = {};
      for (const [name, child] of Object.entries(schema.properties ?? {})) {
        const pruned = prune(child, (value as Record<string, unknown>)[name], name);
        if (pruned !== undefined) result[name] = pruned;
      }
      return schema.required?.some(name => !(name in result)) ? undefined : result;
    }
    case 'array': {
      if (!Array.isArray(value)) return undefined;
      const items = value.map(item => prune(schema.items ?? {}, item)).filter(item => item !== undefined);
      return items.length < (schema.minItems ?? 0) ? undefined : items.slice(0, schema.maxItems);
    }
    case 'string':
      return typeof value === 'string' && (!schema.enum || schema.enum.includes(value)) && (!key || settled(key, value))
        ? value : undefined;
    case 'integer': return Number.isInteger(value) ? value : undefined;
    case 'number': return typeof value === 'number' ? value : undefined;
    case 'boolean': return typeof value === 'boolean' ? value : undefined;
    default: return value;
  }
}

export function draftArguments(schema: JsonSchema, partial: unknown): unknown | null {
  return prune(schema, partial) ?? null;
}

export interface Draft { name: string; arguments: unknown }

/**
 * The card a card tool's call shows while the model still writes it, or null while there is nothing worth drawing.
 * Its first frame waits for the schema's required fields, so a card never opens blank.
 */
export function sceneDraft(tools: readonly SceneTool[], name: string, partial: unknown): Draft | null {
  const tool = tools.find(candidate => candidate.definition.name === name);
  if (!tool?.drafts) return null;
  const args = tool.draftArguments ? tool.draftArguments(partial) : draftArguments(tool.definition.parameters as JsonSchema, partial);
  return args === null ? null : { name, arguments: args };
}

/**
 * The cards a half-written call shows, by position: a card tool's call is one card; a tool that runs other tools (repl) has one
 * position per card call written inside it, null where that call has nothing worth drawing yet.
 */
export function sceneDrafts(tools: readonly SceneTool[], name: string, partial: unknown): (Draft | null)[] {
  const tool = tools.find(candidate => candidate.definition.name === name);
  if (!tool) return [];
  if (!tool.draft) return [sceneDraft(tools, name, partial)];
  const { functions } = tool;
  return functions ? tool.draft(partial).map(inner => sceneDraft(functions, inner.name, inner.arguments)) : [];
}
