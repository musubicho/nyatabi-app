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
 * The card a call shows while the model still writes it, or null while there is nothing worth drawing.
 * A card tool's first frame waits for its schema's required fields, so a card never opens blank; a tool that runs
 * other tools (repl) names the call inside it that is being written.
 */
export function sceneDraft(tools: readonly SceneTool[], name: string, partial: unknown): Draft | null {
  const tool = tools.find(candidate => candidate.definition.name === name);
  if (!tool) return null;
  if (tool.draft) {
    const inner = tool.draft(partial);
    return inner && tool.functions ? sceneDraft(tool.functions, inner.name, inner.arguments) : null;
  }
  if (!tool.drafts) return null;
  const args = draftArguments(tool.definition.parameters as JsonSchema, partial);
  return args === null ? null : { name, arguments: args };
}
