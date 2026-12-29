import type { ToolOutcome } from '../../ports.ts';
import { validateCard } from '../../tools/support/card.ts';
import { ProposalFailure } from '../../tools/support/parse.ts';
import { type SceneTool, type ToolContext, ToolRejection } from '../../tools/support/sceneTool.ts';
import { declarations } from './declarations.ts';
import { drawsCard, scriptDrafts } from './scriptDraft.ts';

export interface CodeLimits {
  /** Script time per repl call, not counting time spent waiting for host functions. */
  cpuMs: number;
  hostCalls: number;
  outputChars: number;
  /** For the whole session (one turn). */
  memoryBytes: number;
}

export const CODE_LIMITS: CodeLimits = { cpuMs: 2000, hostCalls: 50, outputChars: 16_000, memoryBytes: 32 * 1024 * 1024 };
/** In a chat with an attached file: an import pages through thousands of rows and maps each one. */
export const FILE_CODE_LIMITS: CodeLimits = { ...CODE_LIMITS, cpuMs: 10_000, hostCalls: 200 };

/**
 * One evaluation in a session. The engine keeps one context per session: on the first request it installs a global
 * host(name, argumentsJSON) function and evaluates setup; then it evaluates source as global code with top-level await
 * (JS_EVAL_FLAG_ASYNC), stores the resulting promise in globalThis.__pending, evaluates "__settle()", runs pending jobs,
 * and reads globalThis.__output. repl wraps the model's code in an async function body (see body), so its
 * declarations never reach the global scope and a failed script leaves nothing behind.
 */
export interface CodeRequest {
  session: string;
  setup: string;
  source: string;
  limits: CodeLimits;
}

export interface CodeOutcome {
  status: 'ok' | 'error' | 'timeout';
  /** The JSON in __output for ok; the engine's error message otherwise. */
  output: string;
}

/** Answers one call from the script: JSON arguments in, JSON `{ value }` or `{ error }` out. */
export type CodeHostCall = (name: string, argumentsJSON: string) => Promise<string>;

export interface CodeHost {
  run(request: CodeRequest, call: CodeHostCall, signal: AbortSignal): Promise<CodeOutcome>;
  /** Ends the session, stopping a script that is still running. */
  close(session: string): void;
  /** How long repl waits before answering { running }, and how long poll waits. Defaults 10 s and 30 s. */
  waitMs?: number;
  pollMs?: number;
}

/** Runs the model's code as the body of an async function: return gives the result, and declarations stay local. */
export const body = (code: string) => `await (async () => {\n${code}\n})();`;

/** Installs the functions inside a closure, so model code never sees host; tools.describe answers from described, with no host call. */
export function setup(names: readonly string[], described: Record<string, string> = {}, positional: Record<string, readonly string[]> = {}): string {
  return `(() => {
  const host = globalThis.host;
  delete globalThis.host;
  let logs = [];
  const text = value => typeof value === 'string' ? value : JSON.stringify(value);
  globalThis.console = { log: (...values) => { logs.push(values.map(text).join(' ')); } };
  const tools = {};
  const positional = ${JSON.stringify(positional)};
  for (const name of ${JSON.stringify(names)}) {
    tools[name] = (...values) => {
      const keys = positional[name];
      // A function with positional parameters also takes them one by one: run('ledger.markDone', {}).
      const args = keys && (values.length > 1 || typeof values[0] === 'string') ? Object.fromEntries(keys.map((key, i) => [key, values[i]]).filter(([, value]) => value !== undefined)) : values[0];
      const reply = JSON.parse(host(name, JSON.stringify(args === undefined ? {} : args)));
      if ('error' in reply) throw new Error(reply.error);
      return reply.value;
    };
  }
  const described = ${JSON.stringify(described)};
  tools.describe = name => {
    if (!Object.hasOwn(described, name)) throw new Error('No function named ' + name + '.');
    return described[name];
  };
  globalThis.tools = Object.freeze(tools);
  const settle = (ok, payload) => {
    const taken = logs;
    logs = [];
    try { globalThis.__output = JSON.stringify(ok ? { ok, value: payload === undefined ? null : payload, logs: taken } : { ok, error: payload, logs: taken }); }
    catch (error) { globalThis.__output = JSON.stringify({ ok: false, error: 'The result is not JSON: ' + error.message, logs: taken }); }
  };
  globalThis.__settle = () => {
    const pending = globalThis.__pending;
    delete globalThis.__pending;
    delete globalThis.__output;
    Promise.resolve(pending).then(result => settle(true, result && result.value),
      error => settle(false, error && error.message ? (error.name ? error.name + ': ' : '') + error.message : String(error)));
  };
})();`;
}

function cut(text: string, limit: number): string {
  return text.length <= limit ? text : `${text.slice(0, limit)}…[truncated ${text.length - limit} characters]`;
}

// What a script's calls left for its result: the cards to show and whether a call ends the reply.
// proposals numbers the propose_* and show_card calls in the order they run, as the drafts drawn while the script was written and the chat's
// steps number them; other card tools (feedback) draw no draft and take no place.
interface Found { cards: { card: string; cardKind?: 'expenseBackfill'; choice: boolean }[]; endsTurn: boolean; committed: string[]; proposals: number; failed?: boolean }

// How many rows a read returned, for the step the chat shows: an array, a file page's rows, or the one list in an object.
function rowCount(value: unknown): number | undefined {
  if (Array.isArray(value)) return value.length;
  if (!value || typeof value !== 'object') return undefined;
  const record = value as Record<string, unknown>;
  if (Array.isArray(record.rows)) return record.rows.length;
  const lists = Object.values(record).filter(Array.isArray);
  return lists.length === 1 ? lists[0].length : undefined;
}

// Ends the step progress started, with the reply the script gets: its error, or for a value the rows it holds.
function stepEnd(reply: string) {
  const parsed = JSON.parse(reply) as { value?: unknown; error?: string };
  const count = 'error' in parsed ? undefined : rowCount(parsed.value);
  return { result: { content: [{ type: 'text', text: parsed.error ?? '' }], details: count === undefined ? {} : { count } }, isError: 'error' in parsed };
}

function call(tools: Map<string, SceneTool>, context: ToolContext, limits: CodeLimits, found: Found): CodeHostCall {
  let calls = 0;
  return async (name, argumentsJSON) => {
    let tool = tools.get(name);
    if (!tool) return JSON.stringify({ error: `${name} is not available.` });
    if (++calls > limits.hostCalls) return JSON.stringify({ error: `A script can make at most ${limits.hostCalls} calls.` });
    let args = JSON.parse(argumentsJSON) as unknown;
    const toolCallId = `${context.toolCallId}:${calls}`;
    // Each tool checks its own arguments; the SDK's schema check is not bundled into bare JavaScriptCore.
    const inner = { ...context, toolCallId };
    const problem = context.checkArguments?.(tool.definition, args);
    if (problem) return JSON.stringify({ error: problem });
    // A call that stands for another runs as that one, with its arguments checked the same way (tools.run with a card tool's operation).
    let routed = false;
    try {
      const route = tool.route?.(args);
      if (route) {
        const target = tools.get(route.name);
        if (!target) return JSON.stringify({ error: `${route.name} is not available in this chat.` });
        const targetProblem = context.checkArguments?.(target.definition, route.args);
        if (targetProblem) return JSON.stringify({ error: targetProblem });
        [tool, args, routed] = [target, route.args, true];
      }
    } catch (error) {
      if (error instanceof ProposalFailure) return JSON.stringify({ error: error.message });
      throw error;
    }
    const { definition } = tool;
    try { await tool.validate?.(args, inner); } catch (error) {
      if (error instanceof ToolRejection) return JSON.stringify({ error: error.message });
      throw error;
    }
    context.progress?.(definition.name, args, toolCallId);
    let reply: string | undefined;
    try {
      reply = await perform(tool, args, inner, context, found, routed);
      return reply;
    } finally {
      const end = reply === undefined ? { result: { content: [{ type: 'text', text: 'The call failed.' }], details: {} }, isError: true } : stepEnd(reply);
      context.progressEnd?.(toolCallId, end.result, end.isError);
    }
  };
}

// Runs one call a script makes and answers it as JSON { value } or { error }.
async function perform(tool: SceneTool, args: unknown, inner: ToolContext, context: ToolContext, found: Found, routed = false): Promise<string> {
  const { name } = tool.definition;
  const { toolCallId } = inner;
  if (tool.card) {
    // The card the script was drawn with may hold only its literal fields; show it whole before it is created.
    // A routed call has no draft: the drafts follow the tools.propose_* calls written in the script.
    if (drawsCard(name) && !routed) await context.draft?.(name, args, toolCallId, found.proposals++);
    // The inner call's own id: a card that acts at once (tools.run) keys its call by it, so a rerun script finds it already done.
    const outcome = await validateCard(tool, args, inner);
    if ('error' in outcome) return JSON.stringify({ error: outcome.error });
    if (!context.commitInner) return JSON.stringify({ error: `${name} is not available.` });
    const committed = await context.commitInner({ innerId: toolCallId, name, arguments: JSON.stringify(args), outcome });
    const text = (JSON.parse(committed.resultJSON) as { content: { type: string; text: string }[] }).content.map(block => block.text).join('');
    if (committed.isError) return JSON.stringify({ error: committed.errorMessage ?? text });
    if (tool.endsTurn) found.endsTurn = true;
    const value = JSON.parse(text) as { proposalId?: unknown };
    found.committed.push(`${name} (proposal ${String(value.proposalId)})`);
    return JSON.stringify({ value });
  }
  const outcome: ToolOutcome = tool.run ? await tool.run(args, inner) : { error: `${name} is not available.` };
  if ('error' in outcome) return JSON.stringify({ error: outcome.error });
  if (!('text' in outcome)) return JSON.stringify({ error: `${name} returned no result.` });
  if (outcome.card) found.cards.push({ card: outcome.card, ...(outcome.cardKind ? { cardKind: outcome.cardKind } : {}), choice: outcome.choice === true });
  if (tool.endsTurn) found.endsTurn = true;
  let value: unknown = outcome.text;
  try { value = JSON.parse(outcome.text); } catch { /* plain text results stay strings */ }
  return JSON.stringify({ value });
}

/** A script started by repl in this turn. */
interface Script { id: string; done: Promise<ToolOutcome>; outcome?: ToolOutcome; found: Found }
export interface CodeState { next: number; current?: Script }

// The card a script's result shows. A pick card wins over a nearby card from the same script: it is what the user answers next.
function shownCard({ cards }: Found): { card?: string; cardKind?: 'expenseBackfill'; choice?: boolean } {
  const shown = [...cards].reverse().find(entry => entry.choice) ?? cards.at(-1);
  return shown ? { card: shown.card, ...(shown.cardKind ? { cardKind: shown.cardKind } : {}), ...(shown.choice ? { choice: true } : {}) } : {};
}

// A failed script keeps what its calls already did: cards it committed are in the chat (a retry must not make them again), and
// a card from a read (the message's one nearby search) stays on the result, with its expiry, instead of being lost.
function failure(message: string, limits: CodeLimits, found: Found): ToolOutcome {
  found.failed = true;
  const kept = found.committed.length ? `\nCards this script created before it stopped are already in the chat: ${found.committed.join(', ')}. Do not create them again.` : '';
  const text = cut(message, limits.outputChars - kept.length) + kept;
  const card = shownCard(found);
  return card.card ? { text, ...card } : { error: text };
}

function result(outcome: CodeOutcome, limits: CodeLimits, found: Found): ToolOutcome {
  if (outcome.status === 'timeout') return failure(`The script passed its ${limits.cpuMs} ms time limit and was stopped. Do less work per call.`, limits, found);
  if (outcome.status === 'error') return failure(outcome.output, limits, found);
  let parsed: { ok: boolean; value?: unknown; error?: string; logs?: string[] };
  try { parsed = JSON.parse(outcome.output); } catch { return failure('The script did not finish.', limits, found); }
  const logs = parsed.logs?.length ? `\nLogs:\n${parsed.logs.join('\n')}` : '';
  if (!parsed.ok) return failure(`Script failed\nError: ${parsed.error}${logs}`, limits, found);
  const value = parsed.value === null || parsed.value === undefined
    ? (logs ? '' : '\nNothing was returned. End the script with return <value> to get a value back.')
    : `\nResult: ${JSON.stringify(parsed.value)}`;
  return { text: cut(`Script completed${value}${logs}`, limits.outputChars), ...shownCard(found) };
}

// The model sees a finished script's result now; if a call in it ends the reply, the turn stops after this result.
function deliver(script: Script, outcome: ToolOutcome, context: ToolContext): ToolOutcome {
  if (outcome === script.outcome && script.found.endsTurn && !script.found.failed) context.turn.endsTurn = true;
  return outcome;
}

async function wait(script: Script, ms: number): Promise<ToolOutcome> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const late = new Promise<null>(resolve => { timer = setTimeout(() => resolve(null), ms); });
  try {
    const outcome = await Promise.race([script.done, late]);
    return outcome ?? { text: `Script running with id ${script.id}. Call poll with id ${script.id}.` };
  } finally {
    clearTimeout(timer);
  }
}

const INTERRUPTED = 'The reply was interrupted and restarted: cards created before the interruption are already in the chat. Do not create them again.';
const interrupted = (outcome: ToolOutcome, recovered?: boolean): ToolOutcome =>
  recovered && 'error' in outcome ? { error: `${INTERRUPTED}\n${outcome.error}` } : outcome;

function state(context: ToolContext, code: CodeHost): CodeState {
  if (!context.turn.code) {
    context.turn.code = { next: 0 };
    // One sandbox session per turn; it ends with the turn, whatever its outcome.
    (context.turn.onEnd ??= []).push(() => code.close(context.runId));
  }
  return context.turn.code;
}

export function replTool(inner: readonly SceneTool[]): SceneTool {
  const tools = new Map(inner.map(tool => [tool.definition.name, tool]));
  const declared = declarations(inner);
  const prelude = setup([...tools.keys()], declared.described,
    Object.fromEntries(inner.filter(tool => tool.positional).map(tool => [tool.definition.name, tool.positional!])));
  return {
    readOnly: true,
    functions: inner,
    draft: scriptDrafts,
    definition: {
      name: 'repl',
      execution: 'client',
      label: 'Run code',
      description: `Run JavaScript on this phone as the body of an async function: return the value you want back; console.log output comes back too. Nothing carries over between repl calls, so read and compute in one script. Call tools.<name>(args) as declared below: calls return plain values (await is optional), and a failing call throws an Error you can catch. Money amounts are decimal strings: scale each to an integer by 10^d, d being the decimals the currency's amounts use (JPY 0, most 2, KWD 3), compute on those integers, round once at the end, half away from zero also for negatives, and format back with d decimals; never add raw floating-point amounts. Proposal functions take member names, not participant IDs. No network or timers. A script still running after a few seconds answers "Script running with id N"; call poll with that id.

${declared.text}`,
      parameters: {
        type: 'object', additionalProperties: false, required: ['code'],
        properties: { code: { type: 'string', minLength: 1, maxLength: 14000, description: 'JavaScript function body; return the result.' } },
      },
      instructions: 'Every tool this prompt names is a function on tools inside repl, with its notes in the declaration. Use repl to read data, compute and create cards, chaining several calls in one script when a question needs them. Answer simple arithmetic directly without repl.',
    },
    run: async (args, context) => {
      const code = context.host.code;
      if (!code) return { error: 'Running code is not available on this device.' };
      const current = state(context, code);
      if (current.current && !current.current.outcome) return { error: `Script ${current.current.id} is still running. Call poll with id ${current.current.id} first.` };
      const { code: source } = args as { code: string };
      const found: Found = { cards: [], endsTurn: false, committed: [], proposals: 0 };
      const limits = context.turn.attachedFiles ? FILE_CODE_LIMITS : CODE_LIMITS;
      const script: Script = { id: String(++current.next), done: Promise.resolve({ error: '' }), found };
      script.done = code.run({ session: context.runId, setup: prelude, source: body(source), limits }, call(tools, context, limits, found), context.signal)
        .then(outcome => result(outcome, limits, found))
        .then(outcome => { script.outcome = outcome; return outcome; });
      current.current = script;
      return interrupted(deliver(script, await wait(script, code.waitMs ?? 10_000), context), context.turn.recovering);
    },
  };
}

export const pollTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'poll',
    execution: 'client',
    label: 'Run code',
    description: 'Wait for a repl script that answered "Script running with id N", and return its result; answers the same again if it is still running.',
    parameters: { type: 'object', additionalProperties: false, required: ['id'], properties: { id: { type: 'string', minLength: 1 } } },
  },
  run: async (args, context) => {
    const { id } = args as { id: string };
    const script = context.turn.code?.current;
    if (!script || script.id !== id) return interrupted({ error: `No script ${id} in this reply.` }, context.turn.recovering);
    return deliver(script, await wait(script, context.host.code?.pollMs ?? 30_000), context);
  },
};
