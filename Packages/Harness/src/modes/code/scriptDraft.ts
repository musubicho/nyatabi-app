import { parse } from 'acorn-loose';

interface Node { type: string; start: number; [key: string]: unknown }

const isNode = (value: unknown): value is Node => typeof value === 'object' && value !== null && typeof (value as Node).type === 'string';

function visit(node: Node, enter: (node: Node) => void) {
  enter(node);
  for (const [key, value] of Object.entries(node)) {
    if (key === 'loc') continue;
    if (Array.isArray(value)) { for (const child of value) if (isNode(child)) visit(child, enter); }
    else if (isNode(value)) visit(value, enter);
  }
}

const UNKNOWN = Symbol('unknown');

// The value a script spells out: literals, arrays and objects of them, and names bound by const to one. Anything computed is unknown.
function literal(node: Node | null | undefined, constants: Map<string, unknown>): unknown {
  if (!node) return UNKNOWN;
  switch (node.type) {
    case 'Literal': return node.value instanceof RegExp || typeof node.value === 'bigint' ? UNKNOWN : node.value;
    case 'TemplateLiteral': {
      const quasis = node.quasis as { value: { cooked: string | null } }[];
      return (node.expressions as Node[]).length === 0 && quasis[0]?.value.cooked != null ? quasis[0].value.cooked : UNKNOWN;
    }
    case 'Identifier': return constants.has(node.name as string) ? constants.get(node.name as string) : UNKNOWN;
    case 'UnaryExpression': {
      const value = node.operator === '-' ? literal(node.argument as Node, constants) : UNKNOWN;
      return typeof value === 'number' ? -value : UNKNOWN;
    }
    case 'ArrayExpression':
      return (node.elements as (Node | null)[]).map(element => literal(element, constants)).filter(value => value !== UNKNOWN);
    case 'ObjectExpression': {
      const object: Record<string, unknown> = {};
      for (const property of node.properties as Node[]) {
        if (property.type !== 'Property' || property.computed || property.kind !== 'init') continue;
        const key = property.key as Node;
        const name = key.type === 'Identifier' ? key.name : key.type === 'Literal' ? key.value : undefined;
        if (typeof name !== 'string' || name === '✖') continue;
        const value = literal(property.value as Node, constants);
        if (value !== UNKNOWN) object[name] = value;
      }
      return object;
    }
    default: return UNKNOWN;
  }
}

/**
 * The proposal a half-written repl script will make first: its first tools.propose_*() call and the arguments it spells out.
 * The chat shows one draft card; the first call is the card the script creates first, so the draft never flips back to it.
 * acorn-loose parses the unfinished code; a string cut mid-token comes back with the characters written so far, as a
 * streamed JSON string does, and the card draft's own checks hold back half a date or time.
 */
export function scriptDraft(partial: unknown): { name: string; arguments: unknown } | null {
  const code = partial && typeof partial === 'object' && 'code' in partial ? partial.code : undefined;
  if (typeof code !== 'string' || !code.includes('tools.propose_')) return null;
  let program: Node;
  try {
    program = parse(code, { ecmaVersion: 'latest', allowAwaitOutsideFunction: true, allowReturnOutsideFunction: true }) as unknown as Node;
  } catch {
    return null;
  }
  const constants = new Map<string, unknown>();
  let call: { node: Node; name: string } | undefined;
  visit(program, node => {
    if (node.type === 'VariableDeclaration' && node.kind === 'const') {
      for (const declarator of node.declarations as Node[]) {
        const id = declarator.id as Node;
        if (id.type !== 'Identifier') continue;
        const value = literal(declarator.init as Node | null, constants);
        if (value !== UNKNOWN) constants.set(id.name as string, value);
      }
    }
    if (node.type !== 'CallExpression') return;
    const callee = node.callee as Node;
    const object = callee.object as Node | undefined;
    const property = callee.property as Node | undefined;
    const name = property?.type === 'Identifier' ? property.name : undefined;
    if (callee.type === 'MemberExpression' && !callee.computed && object?.type === 'Identifier' && object.name === 'tools'
      && typeof name === 'string' && name.startsWith('propose_') && (!call || node.start < call.node.start)) call = { node, name };
  });
  if (!call) return null;
  const args = literal((call.node.arguments as Node[])[0], constants);
  if (!args || typeof args !== 'object' || Array.isArray(args)) return null;
  return { name: call.name, arguments: args };
}
