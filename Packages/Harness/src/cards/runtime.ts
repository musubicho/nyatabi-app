import type { CodeHost, CodeLimits } from '../modes/code/repl.ts';
import { COMPONENT_NAMES, INPUT_DEFAULTS } from './components.ts';

/** One node of a rendered card: a component with JSON props (handlers named, not held), or a #text leaf. */
export interface CardNode {
  id: string;
  type: string;
  props: Record<string, unknown>;
  children: CardNode[];
  handlers?: string[];
}

/** What a card keeps between sessions: its useState values by component path, and its uncontrolled inputs by name. */
export interface CardHooks {
  state: Record<string, unknown[]>;
  inputs: Record<string, unknown>;
}

export interface CardRender { tree: CardNode[]; hooks: CardHooks }
export interface CardSubmit extends CardRender { values: Record<string, unknown>; summary: string | null }

export class CardRuntimeError extends Error {}

/** Per render or event: 50 ms of script time and 8 MB for the card. No host calls. */
export const CARD_LIMITS: CodeLimits = { cpuMs: 50, hostCalls: 0, outputChars: 0, memoryBytes: 8 * 1024 * 1024 };

/**
 * The card runtime, evaluated as a QuickJS session's setup: component tags as globals, h and Fragment, the hooks, and
 * globalThis.__card with load, render, settings, dispatch and submit. Every call re-renders the whole tree; handlers stay in the
 * session and the tree names them. The app runs the same text in its own QuickJS sessions.
 */
export const CARD_RUNTIME = String.raw`(() => {
  'use strict';
  delete globalThis.host;
  // The app installs the harness's tree check before this runs (AgentSDK/Runtime/build.mjs); it is taken here, before a card loads,
  // so a card cannot replace it. The harness checks the first frame itself.
  const checkTree = typeof globalThis.__checkTree === 'function' ? globalThis.__checkTree : null;
  delete globalThis.__checkTree;
  let scope = 'ledger';
  const NAMES = __NAMES__;
  const INPUT_DEFAULTS = __INPUTS__;
  for (const name of NAMES) Object.defineProperty(globalThis, name, { value: name, enumerable: false });
  const Fragment = '#fragment';
  const own = (object, key) => Object.prototype.hasOwnProperty.call(object, key);
  const h = (type, props, ...children) => ({ $$element: true, type, props: props || {}, children });
  const isElement = value => !!value && typeof value === 'object' && value.$$element === true;

  // In a draft, data is not read yet: every read of it is this placeholder, drawn as a skeleton.
  const MARK = '\u2063';
  const placeholder = (() => {
    const proxy = new Proxy(function () {}, {
      get(_, key) {
        if (key === Symbol.toPrimitive) return hint => hint === 'number' ? NaN : MARK;
        if (key === 'toString' || key === 'valueOf') return () => MARK;
        // A count of unread data is unread too: rows.length + " paid" draws as a skeleton, and loops over it end at once.
        if (key === 'length') return proxy;
        if (key === Symbol.iterator) return function* () {};
        return proxy;
      },
      apply() { return proxy; },
    });
    return proxy;
  })();
  let drafting = false;
  let Body = null;
  let data = null;
  let settings = {};
  let saved = { state: {}, inputs: {} };
  let slots = {};
  let inputs = {};
  let handlers = {};
  let tree = [];
  let current = null;
  let used = null;

  const fail = message => { throw new Error(message); };
  const hookList = name => {
    if (!current) fail(name + ' can only be called while a component renders.');
    return slots[current.path] || (slots[current.path] = []);
  };
  function useState(initial) {
    const list = hookList('useState');
    const index = current.index++;
    if (!(index in list)) {
      const restored = saved.state[current.path];
      const value = restored && index < restored.length && restored[index] !== null && restored[index] !== undefined ? restored[index]
        : typeof initial === 'function' ? initial() : initial;
      list[index] = { kind: 'state', value };
    }
    const slot = list[index];
    if (slot.kind !== 'state') fail('Hooks must run in the same order on every render.');
    return [slot.value, next => { slot.value = typeof next === 'function' ? next(slot.value) : next; }];
  }
  function useMemo(compute, deps) {
    const list = hookList('useMemo');
    const index = current.index++;
    const slot = list[index];
    if (slot && slot.kind !== 'memo') fail('Hooks must run in the same order on every render.');
    const same = slot && Array.isArray(deps) && Array.isArray(slot.deps) && deps.length === slot.deps.length && deps.every((dep, i) => Object.is(dep, slot.deps[i]));
    if (same) return slot.value;
    const value = compute();
    list[index] = { kind: 'memo', deps, value };
    return value;
  }
  function useSetting(id) {
    if (typeof id !== 'string') fail('useSetting takes a setting id string.');
    return own(settings, id) ? settings[id] : null;
  }

  const describe = value => value === null ? 'null' : Array.isArray(value) ? 'an array' : typeof value === 'object' ? 'an object' : typeof value;
  const where = (type, id) => (typeof type === 'function' ? (type.name || 'a component') : type) + ' (' + id + ')';
  const located = (error, label) => new Error('In ' + label + ': ' + (error && error.message ? error.message : String(error)));

  // A prop value as JSON: elements inside it (a Stats value holding <Money />) become { $node } subtrees.
  function plain(value, id, path) {
    if (value === placeholder) return MARK;
    if (isElement(value)) { const out = []; build(value, id + '@' + path, 0, out); return { $node: out.length === 1 ? out[0] : { id: id + '@' + path, type: '#fragment', props: {}, children: out } }; }
    if (Array.isArray(value)) return value.map((item, i) => plain(item, id, path + '.' + i));
    if (value && typeof value === 'object') {
      const out = {};
      for (const key of Object.keys(value)) out[key] = plain(value[key], id, path + '.' + key);
      return out;
    }
    if (typeof value === 'function') fail('Only on* props, summary and functions in handlers can hold functions; ' + path + ' holds one.');
    if (typeof value === 'number' && !Number.isFinite(value)) return null;
    return value;
  }

  function build(node, parentId, slot, out) {
    if (node === null || node === undefined || typeof node === 'boolean') return;
    if (node === placeholder || (drafting && ((typeof node === 'string' && node.includes(MARK)) || (typeof node === 'number' && Number.isNaN(node))))) {
      out.push({ id: parentId + '/' + slot, type: '#placeholder', props: {}, children: [] });
      return;
    }
    if (Array.isArray(node)) { node.forEach((child, i) => build(child, parentId + '/' + slot, i, out)); return; }
    if (typeof node === 'string' || typeof node === 'number') {
      out.push({ id: parentId + '/' + slot, type: '#text', props: { text: String(node) }, children: [] });
      return;
    }
    if (!isElement(node)) fail('A card renders elements, text and numbers, not ' + describe(node) + '.');
    const key = node.props.key;
    const id = parentId + '/' + (key !== undefined && key !== null ? 'k:' + String(key) : slot);
    if (node.type === Fragment) { node.children.forEach((child, i) => build(child, id, i, out)); return; }
    if (typeof node.type === 'function') {
      const frame = { path: id + ':' + (node.type.name || 'Component'), index: 0 };
      used.add(frame.path);
      const previous = current;
      current = frame;
      let result;
      try {
        const props = Object.assign({}, node.props);
        delete props.key;
        if (node.children.length) props.children = node.children.length === 1 ? node.children[0] : node.children;
        result = node.type(props);
      } catch (error) {
        throw error && error.located ? error : Object.assign(located(error, where(node.type, id)), { located: true });
      } finally {
        current = previous;
      }
      build(result, parentId, (key !== undefined && key !== null ? 'k:' + String(key) : slot) + '.' + (node.type.name || 'c'), out);
      return;
    }
    if (typeof node.type !== 'string') fail('Unknown element type ' + describe(node.type) + '.');
    const props = {};
    const names = [];
    for (const name of Object.keys(node.props)) {
      if (name === 'key' || name === 'children') continue;
      const value = node.props[name];
      if (typeof value === 'function' && value !== placeholder) { handlers[id + '#' + name] = value; names.push(name); continue; }
      props[name] = plain(value, id, name);
    }
    if (own(INPUT_DEFAULTS, node.type) && typeof props.name === 'string' && !own(props, 'value')) {
      if (!own(inputs, props.name)) inputs[props.name] = own(props, 'defaultValue') ? props.defaultValue : start(node.type, props);
      props.value = inputs[props.name];
    }
    const children = [];
    node.children.forEach((child, i) => build(child, id, i, children));
    const result = { id, type: node.type, props, children };
    if (names.length) result.handlers = names;
    out.push(result);
  }

  // An uncontrolled input's first value: a Stepper starts inside its range.
  function start(type, props) {
    const value = INPUT_DEFAULTS[type];
    if (type !== 'Stepper') return value;
    const low = typeof props.min === 'number' ? props.min : -Infinity;
    const high = typeof props.max === 'number' ? props.max : Infinity;
    return Math.min(Math.max(value, low), high);
  }

  function serialize() {
    const state = {};
    for (const path of Object.keys(slots)) state[path] = slots[path].map(slot => slot && slot.kind === 'state' ? slot.value : null);
    return { state, inputs: Object.assign({}, inputs) };
  }

  function render() {
    if (!Body) fail('No card is loaded.');
    handlers = {};
    used = new Set();
    const out = [];
    build(h(Body, { data }), 'r', 0, out);
    for (const path of Object.keys(slots)) if (!used.has(path)) delete slots[path];
    // Every frame meets the rules the first one did; a frame that breaks them is never drawn.
    if (checkTree && !drafting) checkTree(out, scope);
    tree = out;
    return { tree, hooks: serialize() };
  }

  function findNode(nodes, id) {
    for (const node of nodes) {
      if (node.id === id) return node;
      const inner = findNode(node.children, id);
      if (inner) return inner;
    }
    return null;
  }
  function call(id, name, args) {
    const handler = handlers[id + '#' + name];
    if (!handler) return undefined;
    try { return handler.apply(null, args); } catch (error) { throw new Error('In ' + name + ' of ' + id + ': ' + (error && error.message ? error.message : String(error))); }
  }
  function collect(nodes, values) {
    for (const node of nodes) {
      if (own(INPUT_DEFAULTS, node.type) && typeof node.props.name === 'string') values[node.props.name] = node.props.value;
      collect(node.children, values);
    }
    return values;
  }

  globalThis.__card = Object.freeze({
    load(program) {
      const make = (0, eval)(program);
      if (typeof make !== 'function') fail('The card program did not load.');
      Body = make(h, Fragment, useState, useMemo, useSetting);
      if (typeof Body !== 'function') fail('A card needs export default function Body({ data }) { return (…) }.');
      return true;
    },
    render(options) {
      options = options || {};
      drafting = options.draft === true;
      data = drafting ? placeholder : own(options, 'data') ? options.data : null;
      settings = options.settings || {};
      scope = options.scope === 'home' ? 'home' : 'ledger';
      if (options.hooks) { saved = { state: options.hooks.state || {}, inputs: options.hooks.inputs || {} }; slots = {}; inputs = Object.assign({}, saved.inputs); }
      return render();
    },
    settings(next) { settings = next || {}; return render(); },
    dispatch(event) {
      const node = findNode(tree, event.node);
      if (!node) fail('No control ' + event.node + ' on the card.');
      if (event.event === 'change') {
        // An uncontrolled named input keeps its value here; a controlled one hears it through onChange.
        if (typeof node.props.name === 'string' && own(inputs, node.props.name)) inputs[node.props.name] = event.value;
        call(node.id, 'onChange', [event.value]);
      } else if (event.event === 'press') {
        call(node.id, 'onPress', []);
      } else fail('Unknown event ' + event.event + '.');
      return render();
    },
    submit() {
      const values = collect(tree, {});
      const submit = (function first(nodes) { for (const node of nodes) { if (node.type === 'Submit') return node; const inner = first(node.children); if (inner) return inner; } return null; })(tree);
      if (submit) call(submit.id, 'onSubmit', [values]);
      const rendered = render();
      const summary = submit ? call(submit.id, 'summary', [values]) : undefined;
      return { tree: rendered.tree, hooks: rendered.hooks, values, summary: summary === undefined || summary === null ? null : String(summary) };
    },
  });

  const message = error => error && error.message ? (error.name && error.name !== 'Error' ? error.name + ': ' : '') + error.message : String(error);
  globalThis.__settle = () => {
    const pending = globalThis.__pending;
    delete globalThis.__pending;
    delete globalThis.__output;
    Promise.resolve(pending).then(result => { globalThis.__output = JSON.stringify({ ok: true, value: result && result.value }); },
      error => { globalThis.__output = JSON.stringify({ ok: false, error: message(error) }); });
  };
})();`
  .replace('__NAMES__', JSON.stringify(COMPONENT_NAMES))
  .replace('__INPUTS__', JSON.stringify(INPUT_DEFAULTS));

const NO_HOST = async () => JSON.stringify({ error: 'A card cannot call tools.' });

/** A card loaded into its own QuickJS session through the code host; each method is one run of the session. */
export function cardSession(code: CodeHost, session: string, program: string, signal: AbortSignal, limits: CodeLimits = CARD_LIMITS, setup = CARD_RUNTIME) {
  let loaded = false;
  const run = async <T>(source: string): Promise<T> => {
    const prefix = loaded ? '' : `__card.load(${JSON.stringify(program)});\n`;
    const outcome = await code.run({ session, setup, source: prefix + source, limits }, NO_HOST, signal);
    if (outcome.status === 'timeout') throw new CardRuntimeError(`The card passed its ${limits.cpuMs} ms time limit and was stopped.`);
    if (outcome.status === 'error') throw new CardRuntimeError(outcome.output);
    const parsed = JSON.parse(outcome.output) as { ok: boolean; value?: T; error?: string };
    if (!parsed.ok) throw new CardRuntimeError(parsed.error ?? 'The card failed.');
    loaded = true;
    return parsed.value as T;
  };
  return {
    render: (options: { data?: unknown; settings?: Record<string, unknown>; hooks?: unknown; draft?: boolean; scope?: 'home' | 'ledger' }) => run<CardRender>(`__card.render(${JSON.stringify(options)})`),
    settings: (settings: Record<string, unknown>) => run<CardRender>(`__card.settings(${JSON.stringify(settings)})`),
    dispatch: (event: { node: string; event: 'change' | 'press'; value?: unknown }) => run<CardRender>(`__card.dispatch(${JSON.stringify(event)})`),
    submit: () => run<CardSubmit>('__card.submit()'),
    close: () => code.close(session),
  };
}
