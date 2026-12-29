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

/** The script functions whose cards are drawn while the script is written: the proposals and show_card. */
export const drawsCard = (name: string) => name.startsWith('propose_') || name === 'show_card';

// A template literal the stream cut off: acorn-loose ends it at the cut but keeps only its first line, so take the text itself,
// up to the start of an unfinished ${ … } (a computed part the call itself fills in).
function cutTemplate(node: Node, code: string): string | undefined {
  if (node.end !== code.length || code[node.start] !== '`') return undefined;
  let text = '';
  for (let i = node.start + 1; i < code.length; i++) {
    const char = code[i];
    if (char === '\\') { if (i + 1 < code.length) text += code[++i]; continue; }
    if (char === '$' && code[i + 1] === '{') return undefined;
    text += char;
  }
  return text;
}

// The value a script spells out: literals, arrays and objects of them, and names bound by const to one. Anything computed is unknown.
function literal(node: Node | null | undefined, constants: Map<string, unknown>, code = ''): unknown {
  if (!node) return UNKNOWN;
  switch (node.type) {
    case 'Literal': return node.value instanceof RegExp || typeof node.value === 'bigint' ? UNKNOWN : node.value;
    case 'TemplateLiteral': {
      const cut = cutTemplate(node, code);
      if (cut !== undefined) return cut;
      const quasis = node.quasis as { value: { cooked: string | null } }[];
      return (node.expressions as Node[]).length === 0 && quasis[0]?.value.cooked != null ? quasis[0].value.cooked : UNKNOWN;
    }
    case 'Identifier': return constants.has(node.name as string) ? constants.get(node.name as string) : UNKNOWN;
    case 'UnaryExpression': {
      const value = node.operator === '-' ? literal(node.argument as Node, constants) : UNKNOWN;
      return typeof value === 'number' ? -value : UNKNOWN;
    }
    case 'ArrayExpression':
      return (node.elements as (Node | null)[]).map(element => literal(element, constants, code)).filter(value => value !== UNKNOWN);
    case 'ObjectExpression': {
      const object: Record<string, unknown> = {};
      for (const property of node.properties as Node[]) {
        if (property.type !== 'Property' || property.computed || property.kind !== 'init') continue;
        const key = property.key as Node;
        const name = key.type === 'Identifier' ? key.name : key.type === 'Literal' ? key.value : undefined;
        if (typeof name !== 'string' || name === '✖') continue;
        const value = literal(property.value as Node, constants, code);
        if (value !== UNKNOWN) object[name] = value;
      }
      return object;
    }
    default: return UNKNOWN;
  }
}

/**
 * The cards a half-written repl script will make: each tools.propose_*() or tools.show_card() call in the order it is written, with the arguments
 * it spells out. The chat draws one card per call; the position is the call's place among the cards the script creates, so a
 * card drawn while the script is written is the one its call fills in when it runs. A call whose argument is not an object
 * literal keeps its place with no fields.
 * acorn-loose parses the unfinished code; a string cut mid-token comes back with the characters written so far, as a
 * streamed JSON string does, and the card draft's own checks hold back half a date or time.
 */
export function scriptDrafts(partial: unknown): { name: string; arguments: unknown }[] {
  const code = partial && typeof partial === 'object' && 'code' in partial ? partial.code : undefined;
  if (typeof code !== 'string' || !(code.includes('tools.propose_') || code.includes('tools.show_card'))) return [];
  let program: Node;
  try {
    program = parse(code, { ecmaVersion: 'latest', allowAwaitOutsideFunction: true, allowReturnOutsideFunction: true }) as unknown as Node;
  } catch {
    return [];
  }
  const constants = new Map<string, unknown>();
  const calls: { node: Node; name: string }[] = [];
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
      && typeof name === 'string' && drawsCard(name)) calls.push({ node, name });
  });
  return calls.sort((a, b) => a.node.start - b.node.start).map(call => {
    const args = literal((call.node.arguments as Node[])[0], constants, code);
    return { name: call.name, arguments: args && typeof args === 'object' && !Array.isArray(args) ? args : {} };
  });
}
