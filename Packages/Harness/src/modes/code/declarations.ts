import { treatSchema } from '../../tools/proposeExpense.ts';
import { linkedFields } from '../../tools/support/schema.ts';
import type { SceneTool } from '../../tools/support/sceneTool.ts';
import { money, participant, PROPOSAL_RETURNS, RETURNS } from './returns.ts';

// What a script sees of its functions, as TypeScript. Functions a chat needs rarely get one line in the prompt; the script reads
// the rest with tools.describe(name). Each function's notes (its instructions) are in its doc comment, not in the prompt.
// Expense changes and the footprint reads stay whole: with one line each, the code-mode agent-missing-cases eval missed every
// footprint recall and move (2026-12-26-agent-missing-cases-code).
// read_file and propose_import matter only in a chat with a file, whose attachment text names them.
// show_card is declared whole, but its component declarations (about 3.4k characters, over the trip budget) come with describe: with
// show_card on one line the model answered "where is" questions in words and never composed a card (2026-12-29-ui-cards).
export const LAZY = new Set(['propose_booking', 'propose_plan_changes', 'search_chat_history', 'read_chat_history', 'propose_backfill', 'propose_action', 'read_file',
  'propose_import', 'feedback']);
const PRELUDE_ON_DESCRIBE = new Set(['show_card']);

type Schema = {
  type?: string | string[]; enum?: unknown[]; items?: Schema; properties?: Record<string, Schema>; required?: string[]; description?: string;
  oneOf?: Schema[]; additionalProperties?: boolean; minimum?: number; maximum?: number; minItems?: number; maxItems?: number;
};

// Types written once and used by name. A field's own description is its comment, not part of the type, so it is left out of the key.
const keyOf = (schema: Schema) => { const { description: _, ...type } = schema; return JSON.stringify(type); };
const SHARED: [string, Schema][] = [['Money', money as Schema], ['Participant', participant as Schema], ['Treat', treatSchema as Schema],
  ['Proposal', PROPOSAL_RETURNS as Schema]];

interface Names { shared: Map<string, string>; functions: Map<string, Schema> }

/** Limits the argument check enforces, so a script does not learn them from a failed call. */
function bounds(schema: Schema): string {
  const parts = (['minimum', 'maximum', 'minItems', 'maxItems'] as const).filter(key => schema[key] !== undefined).map(key => `${key}: ${schema[key]}`);
  return parts.length ? `(${parts.join(', ')})` : '';
}

function tsType(schema: Schema, indent: string, names: Names): string {
  // A field checked against another tool's schema: that tool's argument type less the fields the check does not take, or the
  // checked schema itself when it is not a subset of them.
  const link = linkedFields.get(schema) as { like: string; checked: Schema } | undefined;
  if (link) return linkedType(link.like, link.checked, indent, names);
  const shared = names.shared.get(keyOf(schema));
  if (shared) return shared;
  if (schema.oneOf) return schema.oneOf.map(option => tsType(option, indent, names)).join(' | ');
  if (schema.enum) return schema.enum.map(value => JSON.stringify(value).replace(/^"|"$/g, "'")).join(' | ');
  if (Array.isArray(schema.type)) return schema.type.map(type => tsType({ ...schema, type }, indent, names)).join(' | ');
  if (schema.type === 'object' && schema.additionalProperties === true && !Object.keys(schema.properties ?? {}).length) return 'Record<string, unknown>';
  switch (schema.type) {
    case 'null': return 'null';
    case 'string': return 'string';
    case 'integer': case 'number': return 'number';
    case 'boolean': return 'boolean';
    case 'array': {
      const item = tsType(schema.items ?? {}, indent, names);
      return item.includes(' | ') ? `(${item})[]` : `${item}[]`;
    }
    case 'object': {
      const entries = Object.entries(schema.properties ?? {});
      if (!entries.length) return '{}';
      const required = new Set(schema.required ?? []);
      const inner = `${indent}  `;
      const fields = entries.map(([key, value]) => ({ field: `${key}${required.has(key) ? '' : '?'}: ${tsType(value, inner, names)};`,
        note: [value.description?.replace(/\s+/g, ' '), bounds(value)].filter(Boolean).join(' ') }));
      // Fields without comments fit on one line.
      const line = `{ ${fields.map(({ field }) => field).join(' ').replace(/;$/, '')} }`;
      if (fields.every(({ note }) => !note) && !line.includes('\n') && line.length <= 160) return line;
      return `{\n${fields.map(({ field, note }) => `${inner}${field}${note ? ` // ${note}` : ''}`).join('\n')}\n${indent}}`;
    }
    default: return 'unknown';
  }
}

function linkedType(like: string, checked: Schema, indent: string, names: Names): string {
  const own = names.functions.get(like);
  const mine = checked.properties ?? {}, theirs = own?.properties ?? {};
  const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);
  if (!own || Object.keys(mine).some(key => !(key in theirs)) || !same([...(own.required ?? [])].sort(), [...(checked.required ?? [])].sort())) {
    return tsType(checked, indent, names);
  }
  const dropped = Object.keys(theirs).filter(key => !same(theirs[key], mine[key]));
  const type = `Parameters<typeof tools.${like}>[0]`;
  return dropped.length ? `Omit<${type}, ${dropped.map(key => `'${key}'`).join(' | ')}>` : type;
}

const returnsOf = ({ definition, card }: SceneTool): Schema => (RETURNS[definition.name] ?? (card ? PROPOSAL_RETURNS : { type: 'unknown' })) as Schema;

function doc(tool: SceneTool): string {
  const { description, instructions } = tool.definition;
  const lines = [description, ...(instructions ?? '').split('\n')].filter(Boolean).map(line => line.replaceAll('*/', '* /'));
  return lines.length === 1 ? `  /** ${lines[0]} */` : `  /** ${lines[0]}\n${lines.slice(1).map(line => `   * ${line}`).join('\n')} */`;
}

function method(tool: SceneTool, names: Names): string {
  const args = tool.definition.parameters as Schema;
  const returns = tsType(returnsOf(tool), '  ', names);
  if (tool.positional) {
    // Parameters one by one: run(id: string, args?: …).
    const required = new Set(args.required ?? []);
    const params = tool.positional.map(key => `${key}${required.has(key) ? '' : '?'}: ${tsType(args.properties?.[key] ?? {}, '  ', names)}`);
    return `${doc(tool)}\n  ${tool.definition.name}(${params.join(', ')}): ${returns};`;
  }
  const type = tsType(args, '  ', names);
  return `${doc(tool)}\n  ${tool.definition.name}(args${(args.required ?? []).length ? '' : '?'}: ${type}): ${returns};`;
}

// The named types a text uses, also through other named types, written out ahead of it.
function typesFor(text: string, names: Names): string {
  const written = new Map<string, string>();
  const named: [string, () => string][] = [
    ...SHARED.map(([name, schema]): [string, () => string] => [name,
      () => tsType(schema, '', { ...names, shared: new Map([...names.shared].filter(([, other]) => other !== name)) })]),
  ];
  for (let added = true; added;) {
    added = false;
    const scanned = [text, ...written.values()].join('\n');
    for (const [name, render] of named) {
      if (written.has(name) || !new RegExp(`\\b${name}\\b`).test(scanned)) continue;
      written.set(name, `type ${name} = ${render()};`);
      added = true;
    }
  }
  return [...written.values()].join('\n');
}

export interface Declarations {
  /** The declaration the prompt carries. */
  text: string;
  /** Each function's whole declaration, with the types it uses, for tools.describe. */
  described: Record<string, string>;
}

/** The tools object a script sees, as one TypeScript declaration; methods keep the tool names the notes use. */
export function declarations(tools: readonly SceneTool[]): Declarations {
  // Only a function declared whole can lend its argument type.
  const names: Names = { shared: new Map(SHARED.map(([name, schema]) => [keyOf(schema), name])),
    functions: new Map(tools.filter(tool => !LAZY.has(tool.definition.name)).map(tool => [tool.definition.name, tool.definition.parameters as Schema])) };
  const full = tools.filter(tool => !LAZY.has(tool.definition.name));
  const lazy = tools.filter(tool => LAZY.has(tool.definition.name));
  const methods = full.map(tool => method(tool, names));
  const later = full.filter(tool => PRELUDE_ON_DESCRIBE.has(tool.definition.name) && tool.prelude);
  if (lazy.length || later.length) {
    const what = [lazy.length ? 'The functions after this one are listed without them' : '',
      ...later.map(tool => `${tool.definition.name}'s types come only with describe`)].filter(Boolean).join('; ');
    methods.push(`  /** A function's whole declaration and notes, as text. ${what}: return tools.describe(name) from a script before the first call to one. */\n  describe(name: ${[...later, ...lazy].map(tool => `'${tool.definition.name}'`).join(' | ')}${tools.some(tool => tool.describes) ? ' | `${string}.${string}` /* an operation id */' : ''}): string;`);
    methods.push(...lazy.map(tool => `  /** ${tool.definition.description} */\n  ${tool.definition.name}(args: Record<string, unknown>): unknown;`));
  }
  const preludes = full.filter(tool => !PRELUDE_ON_DESCRIBE.has(tool.definition.name)).map(tool => tool.prelude).filter(Boolean);
  const body = [`declare const tools: {\n${methods.join('\n\n')}\n};`, ...preludes].join('\n\n');
  const described = Object.fromEntries(tools.map(tool => {
    const later = LAZY.has(tool.definition.name) || PRELUDE_ON_DESCRIBE.has(tool.definition.name);
    const text = [method(tool, names), ...(later && tool.prelude ? [tool.prelude] : [])].join('\n\n');
    const types = typesFor(text, names);
    return [tool.definition.name, types ? `${types}\n\n${text.trimStart()}` : text.trimStart()];
  }));
  // What else describe answers: an operation's arguments, or the card function that takes them (only when it is in this chat).
  for (const tool of tools) {
    for (const entry of tool.describes?.() ?? []) {
      if (entry.via) {
        if (!described[entry.via]) continue;
        const fixed = entry.fixed ? ` (${Object.entries(entry.fixed).map(([key, value]) => `${key}: ${JSON.stringify(value)}`).join(', ')} is set for you)` : '';
        described[entry.name] = `// ${entry.description}\n// tools.run('${entry.name}', args) takes the arguments of ${entry.via}${fixed}:\n\n${described[entry.via]}`;
      } else {
        described[entry.name] = `/** ${entry.description} */\ntools.run('${entry.name}', ${entry.parameters ? `args: ${tsType(entry.parameters as Schema, '', names)}` : ''})`;
      }
    }
  }
  const types = typesFor(body, names);
  return { text: types ? `${types}\n\n${body}` : body, described };
}
