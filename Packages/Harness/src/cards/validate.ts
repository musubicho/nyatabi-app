import { catalog, findScreen, findSetting } from '../app/catalog.ts';
import { CARD_ICONS, type ComponentName } from './components.ts';
import type { CardNode } from './runtime.ts';

export class CardValidationError extends Error {}

export interface CardScope { scope: 'home' | 'ledger' }

/** The most nodes a card's tree may hold, text included. */
export const CARD_NODE_LIMIT = 200;

type Problem = string | null;
interface Prop { ts: string; check: (value: unknown, scope: CardScope, at: string, problems: string[]) => Problem; required?: boolean; note?: string }
interface Component { props: Record<string, Prop>; handlers?: Record<string, string>; children: 'none' | 'text' | 'any' | 'footer'; doc: string }

const isObject = (value: unknown): value is Record<string, unknown> => !!value && typeof value === 'object' && !Array.isArray(value);
const string: Prop = { ts: 'string', check: value => typeof value === 'string' ? null : 'must be a string' };
const number: Prop = { ts: 'number', check: value => typeof value === 'number' ? null : 'must be a number' };
const boolean: Prop = { ts: 'boolean', check: value => typeof value === 'boolean' ? null : 'must be true or false' };
const oneOf = (...values: string[]): Prop => ({ ts: values.map(value => JSON.stringify(value)).join(' | '),
  check: value => values.includes(value as string) ? null : `must be one of ${values.join(', ')}` });
const required = (prop: Prop): Prop => ({ ...prop, required: true });
const DECIMAL = /^-?\d+(\.\d+)?$/;
const decimal: Prop = { ts: 'string', note: 'decimal string', check: value => typeof value === 'string' && DECIMAL.test(value) ? null : 'must be a decimal string such as "4600" or "12.50"' };
const currency: Prop = { ts: 'string', note: 'ISO 4217', check: value => typeof value === 'string' && /^[A-Z]{3}$/.test(value) ? null : 'must be an ISO 4217 code such as JPY' };
const day: Prop = { ts: 'string', note: 'YYYY-MM-DD', check: value => typeof value === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(value) ? null : 'must be a date as YYYY-MM-DD' };
// A named DatePicker with no value starts empty.
const dayOrEmpty: Prop = { ...day, check: (value, ...rest) => value === null ? null : day.check(value, ...rest) };
const scalar = (value: unknown) => typeof value === 'string' || typeof value === 'number' || typeof value === 'boolean' || value === null;
const anyValue: Prop = { ts: 'string | number | boolean | null', check: value => scalar(value) ? null : 'must be a string, number, true/false or null' };
// Text, a number, or one element (<Money …/>) in a prop.
const content: Prop = {
  ts: 'Content',
  check: (value, scope, at, problems) => {
    if (typeof value === 'string' || typeof value === 'number') return null;
    if (isObject(value) && isObject(value.$node)) { visit(value.$node as unknown as CardNode, scope, problems, { parent: 'text', at }); return null; }
    return 'must be text, a number or an element such as <Money …/>';
  },
};

const settingId: Prop = {
  ts: 'SettingId',
  check: (value, { scope }) => {
    const setting = typeof value === 'string' ? findSetting(value) : undefined;
    if (!setting) return `"${String(value)}" is not a setting in <app_catalog>`;
    if (setting.risk === 'navigate') return `"${setting.id}" is changed only on its screen: use <OpenScreen screen="${setting.screen}" /> instead`;
    if (setting.scope === 'ledger' && scope !== 'ledger') return `"${setting.id}" belongs to a ledger: bind it only in a ledger chat`;
    return null;
  },
};
const screenId: Prop = {
  ts: 'ScreenId',
  check: (value, { scope }) => {
    if (typeof value !== 'string' || !findScreen(value)) return `"${String(value)}" is not a screen in <app_catalog>`;
    if (value.startsWith('ledger.') && scope !== 'ledger') return `"${value}" opens from a ledger chat; ask the user to open that ledger first`;
    return null;
  },
};
const options: Prop = {
  ts: '{ value: string | number; label: string }[]',
  check: value => Array.isArray(value) && value.length >= 2 && value.length <= 12 && value.every(option => isObject(option) && (typeof option.value === 'string' || typeof option.value === 'number') && typeof option.label === 'string')
    ? null : 'must be 2–12 options, each { value, label }',
};
const stats: Prop = {
  ts: '{ value: Content; label: string }[]',
  check: (value, scope, at, problems) => {
    if (!Array.isArray(value) || value.length < 1 || value.length > 4) return 'must be 1–4 items, each { value, label }';
    for (const [i, item] of value.entries()) {
      if (!isObject(item) || typeof item.label !== 'string') return 'must be 1–4 items, each { value, label }';
      const problem = content.check(item.value, scope, `${at}.items[${i}]`, problems);
      if (problem) return `items[${i}].value ${problem}`;
    }
    return null;
  },
};
const points: Prop = {
  ts: '{ x: string | number; y: number }[]',
  check: value => Array.isArray(value) && value.length >= 1 && value.length <= 31 && value.every(point => isObject(point) && (typeof point.x === 'string' || typeof point.x === 'number') && typeof point.y === 'number')
    ? null : 'must be 1–31 points, each { x, y } with a number y',
};
const expense: Prop = {
  ts: 'Expense',
  note: 'a row from read_expenses',
  check: value => isObject(value) && typeof value.id === 'string' && typeof value.merchant === 'string' && isObject(value.total)
    && typeof (value.total as Record<string, unknown>).amount === 'string' && typeof (value.total as Record<string, unknown>).currency === 'string'
    ? null : 'must be an expense from read_expenses, with id, merchant and total',
};

// The props every input shares; the declarations write them once as Input<T>.
const input = (value: Prop, extra: Record<string, Prop> = {}): Record<string, Prop> =>
  ({ name: string, label: string, value, defaultValue: value, note: string, ...extra });
const INPUT_KEYS = ['name', 'label', 'value', 'defaultValue', 'note'];
const INPUT_TYPES: Partial<Record<ComponentName, string>> = { Toggle: 'boolean', Picker: 'string | number', Stepper: 'number', TextField: 'string', DatePicker: 'string' };

export const COMPONENTS: Record<ComponentName, Component> = {
  Section: { props: { title: string }, children: 'any', doc: 'A group of rows under an optional title.' },
  Row: { props: { label: required(string), detail: string, value: content, icon: { ...oneOf(...CARD_ICONS), ts: 'string', note: "an icon show_card's icon takes" } }, children: 'none', doc: 'A read-only row.' },
  Text: { props: { tone: oneOf('secondary', 'warning') }, children: 'text', doc: 'A paragraph; children are text and <Money>.' },
  Note: { props: { tone: oneOf('info', 'warning') }, children: 'text', doc: 'A tinted hint block.' },
  Setting: { props: { id: required(settingId), label: string, note: string }, children: 'none',
    doc: 'Binds an app setting: the user\'s tap changes it at once. The control follows the setting\'s type.' },
  Toggle: { props: input(boolean), handlers: { onChange: '(value: boolean) => void' }, children: 'none', doc: 'A switch.' },
  Picker: { props: input(anyValue, { options: required(options), style: oneOf('segmented', 'menu') }), handlers: { onChange: '(value: string | number) => void' }, children: 'none', doc: 'A choice.' },
  Stepper: { props: input(number, { min: number, max: number, step: number, unit: string }), handlers: { onChange: '(value: number) => void' }, children: 'none', doc: 'A number.' },
  TextField: { props: input(string, { placeholder: string }), handlers: { onChange: '(value: string) => void' }, children: 'none', doc: 'Text input.' },
  DatePicker: { props: input(dayOrEmpty, { min: day, max: day }), handlers: { onChange: '(value: string) => void' }, children: 'none', doc: 'A day.' },
  Button: { props: { label: required(string), role: oneOf('neutral', 'tint') }, handlers: { onPress: '() => void' }, children: 'none',
    doc: 'Changes the card\'s own state (show more, switch a view).' },
  OpenScreen: { props: { screen: required(screenId), label: string }, children: 'none', doc: 'Opens an app screen.' },
  Submit: { props: { label: string }, handlers: { summary: '(values: Record<string, unknown>) => string', onSubmit: '(values: Record<string, unknown>) => void' },
    children: 'none', doc: 'Sends the named inputs to you as the user\'s reply; summary writes the bubble text in the user\'s language. Inside Footer, at most one.' },
  Footer: { props: {}, children: 'footer', doc: 'The bottom bar, last at the top level: OpenScreen on the left, Submit on the right.' },
  Stats: { props: { items: required(stats) }, children: 'none', doc: 'A strip of 1–4 figures.' },
  Money: { props: { amount: required(decimal), currency: required(currency) }, children: 'none', doc: 'An amount in its currency.' },
  ExpenseRow: { props: { expense: required(expense) }, children: 'none', doc: 'An expense; tapping opens it.' },
  Chart: { props: { points: required(points), kind: oneOf('bar', 'line'), highlight: { ...number, note: 'index' }, unit: string }, children: 'none', doc: 'A small chart.' },
};

const FOOTER_ITEMS = new Set(['OpenScreen', 'Submit', 'Button']);
const where = (node: CardNode) => `${node.type} (${node.id})`;

interface Visit { parent: Component['children'] | 'root'; at: string }

function visit(node: CardNode, scope: CardScope, problems: string[], { parent }: Visit) {
  if (node.type === '#text') {
    if (parent !== 'text' && parent !== 'any' && parent !== 'root') problems.push(`Text "${String(node.props.text).slice(0, 30)}" (${node.id}) cannot go here; wrap text in <Text>.`);
    return;
  }
  if (node.type === '#fragment') { for (const child of node.children) visit(child, scope, problems, { parent, at: node.id }); return; }
  const component = COMPONENTS[node.type as ComponentName];
  if (!component) { problems.push(`Unknown component ${node.type} (${node.id}); use one of ${Object.keys(COMPONENTS).join(', ')}.`); return; }
  if (parent === 'text' && node.type !== 'Money') problems.push(`${where(node)} cannot go inside text; only <Money> can.`);
  if (parent === 'footer' && !FOOTER_ITEMS.has(node.type)) problems.push(`Footer holds only OpenScreen, Submit and Button, not ${where(node)}.`);
  if (node.type === 'Footer' && parent !== 'root') problems.push(`${where(node)} must be at the top level, last.`);
  if (node.type === 'Submit' && parent !== 'footer') problems.push(`${where(node)} goes inside <Footer>.`);
  const names = Object.keys(component.props);
  for (const [key, value] of Object.entries(node.props)) {
    const prop = component.props[key];
    if (!prop) { problems.push(`${where(node)} has no prop ${key}; it takes ${names.join(', ') || 'no props'}.`); continue; }
    const problem = prop.check(value, scope, node.id, problems);
    if (problem) problems.push(`${where(node)} ${key} ${problem}.`);
  }
  for (const [key, prop] of Object.entries(component.props)) if (prop.required && !(key in node.props)) problems.push(`${where(node)} needs ${key}.`);
  if (node.type === 'Stepper' && typeof node.props.value === 'number') {
    const { value, min, max } = node.props as { value: number; min?: unknown; max?: unknown };
    if ((typeof min === 'number' && value < min) || (typeof max === 'number' && value > max)) {
      problems.push(`${where(node)} value ${value} is outside ${typeof min === 'number' ? min : ''}…${typeof max === 'number' ? max : ''}.`);
    }
  }
  for (const handler of node.handlers ?? []) {
    if (!component.handlers?.[handler]) problems.push(`${where(node)} does not take ${handler}${component.handlers ? `; it takes ${Object.keys(component.handlers).join(', ')}` : ''}.`);
  }
  if (component.children === 'none' && node.children.length) problems.push(`${where(node)} takes no children.`);
  for (const child of node.children) visit(child, scope, problems, { parent: component.children, at: node.id });
}

function count(value: unknown): number {
  if (Array.isArray(value)) return value.reduce((sum: number, item) => sum + count(item), 0);
  if (!isObject(value)) return 0;
  if (typeof value.type === 'string' && typeof value.id === 'string' && Array.isArray(value.children)) return 1 + count(value.children) + count(value.props);
  return Object.values(value).reduce((sum: number, item) => sum + count(item), 0);
}

const flat = (nodes: CardNode[]): CardNode[] => nodes.flatMap(node => [node, ...flat(node.children)]);

/** Checks a rendered tree against the components, the catalog and the limits; every problem goes into one error. */
export function validateCardTree(tree: CardNode[], scope: CardScope): void {
  const problems: string[] = [];
  const nodes = count(tree);
  if (nodes > CARD_NODE_LIMIT) problems.push(`A card can have at most ${CARD_NODE_LIMIT} nodes; this one has ${nodes}. Show fewer rows.`);
  for (const node of tree) visit(node, scope, problems, { parent: 'root', at: 'r' });
  const all = flat(tree);
  if (all.filter(node => node.type === 'Footer').length > 1) problems.push('A card has at most one Footer.');
  if (all.filter(node => node.type === 'Submit').length > 1) problems.push('A card has at most one Submit.');
  if (!all.some(node => node.type !== '#text')) problems.push('The card renders nothing.');
  if (problems.length) throw new CardValidationError(problems.slice(0, 8).join('\n') + (problems.length > 8 ? `\n…and ${problems.length - 8} more.` : ''));
}

/** A card that is only a button to one screen: the app draws it as a one-line card. */
export function isNavigationOnly(tree: CardNode[]): boolean {
  const nodes = flat(tree).filter(node => node.type !== 'Footer');
  return nodes.length === 1 && nodes[0].type === 'OpenScreen';
}

/** The card components and hooks as TypeScript, for the prompt. Setting and screen ids come from <app_catalog>, which the prompt already has. */
export function cardDeclarations(): string {
  const lines = Object.entries(COMPONENTS).map(([name, component]) => {
    const inputType = INPUT_TYPES[name as ComponentName];
    const own = Object.entries(component.props).filter(([key]) => !inputType || !INPUT_KEYS.includes(key));
    const props = [
      ...own.map(([key, prop]) => `${key}${prop.required ? '' : '?'}: ${prop.ts}`),
      ...Object.entries(component.handlers ?? {}).filter(([key]) => !inputType || key !== 'onChange').map(([key, ts]) => `${key}?: ${ts}`),
      ...(component.children === 'none' ? [] : ['children?: Node']),
    ];
    const type = props.length ? `{ ${props.join('; ')} }` : '{}';
    return `declare function ${name}(p: ${inputType ? `Input<${inputType}>${props.length ? ` & ${type}` : ''}` : type}): Node; // ${component.doc}`;
  });
  return [
    '// show_card source: TSX, export default function Body({ data }) { return (<>…</>); }, data being show_card\'s data. Props marked ? are optional; every component looks right without them.',
    'type SettingId = string; // a setting id from <app_catalog> not marked [N]; [L] ones only in a ledger chat. [N] settings: <OpenScreen> to their screen.',
    'type ScreenId = string; // a screen id from <app_catalog>; ledger.* only in a ledger chat',
    'type Content = string | number | Node; type Expense = { id: string; merchant: string; total: Money; occurred_at?: string; category_id?: string | null };',
    'type Input<T> = { name?: string /* collected on submit */; label?: string; value?: T; defaultValue?: T; note?: string; onChange?: (value: T) => void };',
    ...lines,
    'declare function useState<T>(initial: T | (() => T)): [T, (next: T | ((previous: T) => T)) => void];',
    'declare function useMemo<T>(compute: () => T, deps: unknown[]): T;',
    'declare function useSetting(id: SettingId): string | number | boolean | null; // current value, read-only',
  ].join('\n');
}
