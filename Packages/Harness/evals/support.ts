import { randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname } from 'node:path';
import type { ModelConfig } from '../src/configuration.ts';
import type { ModeName } from '../src/modes/index.ts';
import type { HarnessStore } from '../src/ports.ts';
import { type ChatKind, chatFunctions } from '../src/scenes/index.ts';
import { quickjsCode } from '../test/support/quickjsCode.ts';
import { scriptCall } from '../test/support/script.ts';

export const apiKey = process.env.EVAL_API_KEY ?? process.env.AI_GATEWAY_API_KEY ?? '';

const thinking = process.env.EVAL_THINKING;
if (thinking) {
  const send = globalThis.fetch;
  // pi-ai can only request summarized thinking, which adds latency, so the eval pins thinking and effort on the wire.
  globalThis.fetch = (input, init) => {
    const url = input instanceof Request ? input.url : String(input);
    if (typeof init?.body !== 'string' || !new URL(url).pathname.endsWith('/v1/messages')) return send(input, init);
    const body = JSON.parse(init.body);
    body.thinking = thinking === 'off' ? { type: 'disabled' } : { type: 'adaptive' };
    if (thinking !== 'off') body.output_config = { ...body.output_config, effort: thinking };
    return send(input, { ...init, body: JSON.stringify(body) });
  };
}

export const model: ModelConfig = {
  id: process.env.EVAL_MODEL ?? 'deepseek/deepseek-v4.1-flash',
  name: process.env.EVAL_MODEL ?? 'deepseek/deepseek-v4.1-flash',
  provider: process.env.EVAL_PROVIDER ?? 'vercel',
  api: (process.env.EVAL_API ?? 'anthropic-messages') as ModelConfig['api'],
  baseUrl: process.env.EVAL_BASE_URL ?? 'https://ai-gateway.vercel.sh',
  reasoning: false,
  input: ['text', 'image'],
  contextWindow: Number(process.env.EVAL_CONTEXT_WINDOW ?? 1_000_000),
  maxTokens: Number(process.env.EVAL_MAX_TOKENS ?? 32_768),
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};

export function requireKey(): string {
  if (!apiKey) throw new Error('Set EVAL_API_KEY (or AI_GATEWAY_API_KEY) to run a live eval');
  return apiKey;
}

export function save(path: string, value: unknown): void {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof value === 'string' ? value : JSON.stringify(value, null, 1));
}

// Google Maps terms forbid storing Maps content except place IDs, and the model's text is grounded on it, so only IDs and metrics persist.
export function withoutMapsContent(row: any): unknown {
  const { messages, reply, parsed, call, result, raw, places, ...rest } = row;
  return {
    ...rest,
    status: result?.status,
    usage: (messages ?? []).map((entry: any) => entry.message?.usage).filter(Boolean),
    recommendedIds: parsed?.recommendations?.map((item: any) => item.id),
    call: call && {
      arguments: call.arguments, request: call.request, requestedAt: call.requestedAt, status: call.status,
      durationMs: call.durationMs, error: call.error === undefined ? undefined : 'provider or transport error (body not stored)',
      placeIds: (call.places ?? []).map((place: any) => place.id), eligibleIds: call.eligibleIds,
    },
  };
}

// Until classic goes away, home, ledger and trip chats run in code mode (a host with a code engine) or with the classic tools.
// EVAL_MODE=classic|code picks the arm (default code); write each arm's results to its own directory.
export const evalMode: ModeName = process.env.EVAL_MODE === 'classic' ? 'classic' : 'code';
/** Host fields that select the mode: a QuickJS code engine for code mode, nothing for classic. */
export const modeHost = (mode: ModeName = evalMode) => (mode === 'code' ? { code: quickjsCode() } : {});
export { quickjsCode } from '../test/support/quickjsCode.ts';
export { resultValue, scriptCall } from '../test/support/script.ts';

export interface InnerCall { name: string; arguments: any; toolCallId: string }

/** A function the model called, from a host tool_start event: a classic tool call, or a call inside a repl script (never repl or poll). */
export function innerCall(event: any): InnerCall | undefined {
  if (event?.type !== 'tool_start' || event.name === 'repl' || event.name === 'poll') return undefined;
  return { name: event.name, arguments: event.arguments, toolCallId: event.toolCallId };
}

/** Proposals this store committed, with their function name, in either mode (a classic tool call or a call inside a script). Call before the turn. */
export function committedCalls(store: Pick<HarnessStore, 'commitInnerCall' | 'commitToolExecution'>): InnerCall[] {
  const calls: InnerCall[] = [];
  const inner = store.commitInnerCall?.bind(store);
  if (inner) store.commitInnerCall = async commit => {
    const committed = await inner(commit);
    if (!committed.isError) calls.push({ name: commit.name, arguments: JSON.parse(commit.arguments), toolCallId: commit.innerId });
    return committed;
  };
  const top = store.commitToolExecution.bind(store);
  store.commitToolExecution = async commit => {
    const committed = await top(commit);
    if (!committed.isError && 'kind' in commit.outcome) calls.push({ name: commit.name, arguments: JSON.parse(commit.arguments), toolCallId: commit.toolCallId });
    return committed;
  };
  return calls;
}

/**
 * Code mode: the functions the chat's scripts called, in the shape the classic evals read from tool calls. A card function's call is
 * ok when its card was committed; other calls count as ok, since a script sees their errors but the eval does not.
 */
export function scriptCalls(kind: ChatKind, inner: InnerCall[], committed: InnerCall[]) {
  const cards = new Set(chatFunctions(kind).filter(tool => tool.card).map(tool => tool.definition.name));
  return inner.map(call => ({ name: call.name, arguments: call.arguments,
    ok: !cards.has(call.name) || committed.some(done => done.toolCallId === call.toolCallId) }));
}

/** A scripted model step that calls one function: a repl script in code mode, the tool itself in classic. */
export const scriptStep = (name: string, input: unknown, mode: ModeName = evalMode) =>
  (mode === 'code' ? scriptCall(name, input) : { name, arguments: JSON.stringify(input) });

/** A chat history with nothing in it, for evals whose fixture has no earlier messages; the model may still search it. */
export const emptyChatHistory = async (_runId: string, operation: 'search' | 'read') =>
  operation === 'search' ? { matches: [], has_more: false, coverage: {}, next_cursor: null } : { messages: [], coverage: {}, previous_cursor: null, next_cursor: null };

export const tokyo = (iso: string) => Date.parse(`${iso}+09:00`);
export const stored = (ms: number) => new Date(ms).toISOString().replace('T', ' ').replace('Z', '');

export interface SyncPushAction {
  id: string;
  ledgerId: string;
  entity: string;
  entityId: string;
  payload: unknown;
}

export async function syncPush(baseURL: string, deviceToken: string, actions: SyncPushAction[], register: string[] = []) {
  const WebSocket = createRequire(new URL('../../../Server/package.json', import.meta.url))('ws');
  const ws = new WebSocket(`${baseURL.replace(/^http/, 'ws')}/api/sync/socket`, { headers: { authorization: `Bearer ${deviceToken}` } });
  const frames: any[] = [];
  let wake = () => {};
  ws.on('message', (raw: Buffer) => {
    frames.push(JSON.parse(raw.toString()));
    wake();
  });
  const next = async (match: (frame: any) => boolean) => {
    const deadline = Date.now() + 30_000;
    for (;;) {
      const index = frames.findIndex(match);
      if (index >= 0) return frames.splice(index, 1)[0];
      if (Date.now() > deadline || ws.readyState > 1) throw new Error(`sync socket closed or timed out; last frames ${JSON.stringify(frames.slice(-3))}`);
      await new Promise<void>((resolve) => {
        wake = resolve;
        setTimeout(resolve, 500);
      });
    }
  };
  await new Promise((resolve, reject) => {
    ws.once('open', resolve);
    ws.once('error', reject);
  });
  try {
    ws.send(JSON.stringify({ type: 'hello', ledgers: [], chatCursor: 0 }));
    await next((frame) => frame.type === 'ready');
    frames.length = 0;
    for (const ledgerId of register) {
      ws.send(JSON.stringify({ type: 'register', ledgerId, shared: false }));
      const reply = await next((frame) => frame.type === 'ledger' && frame.ledgerId === ledgerId);
      if (reply.state !== 'registered') throw new Error(`register ${ledgerId}: ${reply.state}`);
    }
    const msgId = randomUUID();
    ws.send(JSON.stringify({ type: 'push', msgId, actions }));
    const ack = await next((frame) => (frame.type === 'ack' && frame.msgId === msgId) || frame.type === 'error');
    if (ack.type === 'error') throw new Error(`push: ${JSON.stringify(ack)}`);
    return { accepted: ack.accepted as Array<{ id: string; seq: number }>, rejected: ack.rejected as Array<{ id: string; code: string }> };
  } finally {
    ws.close();
  }
}
