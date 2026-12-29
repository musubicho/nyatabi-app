import { native, clearTimers } from './globals.ts';
import 'formdata-polyfill/formdata.min.js';
import { createAgentSession, FatalHostError, type SessionConfig } from '@musubicho/harness/agent';
import {
  assistLedgerForm, createRelayStream, groupCapsule, type GroupCapsuleInput, groupReply, openCapsule, processMemoryJobs, runTurn,
  type HarnessHost, type ModelConfig, type Running, type RelayTransport,
} from '@musubicho/harness';
import { withCatalogPrice } from './pricing.ts';
import { nativeFetch, cancelHTTP } from './nativeFetch.ts';
export { fireTimer } from './globals.ts';
export { receiveHTTP } from './nativeFetch.ts';

let nextId = 0;
let closed = false;
let session: ReturnType<typeof createAgentSession> | undefined;
let harness: { model: ModelConfig; apiKey: string; relay?: RelayTransport; memoryEnabled?: boolean } | undefined;
let codeRuns = 0;
const codeHosts = new Map<number, (name: string, argumentsJSON: string) => Promise<string>>();
let running: Running<unknown> | undefined;
const calls = new Map<number, { resolve(value: unknown): void; reject(error: Error): void; cleanup(): void }>();

function call(method: string, payload: unknown, signal?: AbortSignal): Promise<any> {
  if (closed || signal?.aborted) return Promise.reject(new Error('Runtime closed or cancelled'));
  return new Promise((resolve, reject) => {
    const id = ++nextId;
    const abort = () => { native.nativeCancelCall(id); settle(id, false, JSON.stringify('Aborted')); };
    calls.set(id, { resolve, reject, cleanup: () => signal?.removeEventListener('abort', abort) });
    signal?.addEventListener('abort', abort, { once: true });
    native.nativeCall(id, method, JSON.stringify(payload));
  });
}

export function settle(id: number, success: boolean, json: string) {
  const pending = calls.get(id);
  if (!pending) return;
  calls.delete(id); pending.cleanup();
  try {
    const value = JSON.parse(json);
    if (success) pending.resolve(value); else pending.reject(new Error(String(value)));
  } catch { pending.reject(new Error('Invalid native response JSON')); }
}

export function configure(json: string) {
  if (session || harness || closed) throw new Error('Runtime already configured or closed');
  const parsed = JSON.parse(json);
  if (parsed.harness) {
    harness = { model: withCatalogPrice(parsed.model), apiKey: parsed.apiKey, relay: parsed.relay, memoryEnabled: parsed.memoryEnabled };
    return;
  }
  const config: SessionConfig = parsed;
  session = createAgentSession(config, {
    fetch: nativeFetch,
    checkpoint: (identity, entry) => call('checkpoint', { ...identity, entry }),
    executeTool: async (tool, signal) => {
      const result = await call('tool', tool, signal);
      if (result?.fatalError) throw new FatalHostError(result.fatalError);
      return result;
    },
    hook: (request, signal) => call('hook', request, signal),
    onEvent: event => call('event', event),
  });
}

function port(target: string): any {
  return new Proxy({}, { get: (_, method) => (...args: unknown[]) => call('port', { target, method, args }) });
}

function runHarness(runId: string, input: { entry: string; request: Record<string, any> }) {
  const host: HarnessHost = { sha256: text => native.nativeSHA256(text), store: port('store'), reader: port('reader'), fetch: nativeFetch,
    cloudEnabled: !!harness?.relay,
    emit: event => call('event', event), usage: record => call('usage', record),
    requestLocation: (_toolCallId, signal) => call('port', { target: 'location', method: 'request', args: [] }, signal),
    searchNearby: (request, toolCallId, signal) => call('port', { target: 'nearby', method: 'search', args: [request, toolCallId] }, signal),
    recallFootprint: (request, toolCallId, signal) => call('port', { target: 'footprint', method: 'recall', args: [request, toolCallId] }, signal),
    // Direct operations from the app catalog (tools.run) run in the app, which records nothing until the harness commits the card.
    runOperation: (request, toolCallId, signal) => call('port', { target: 'operations', method: 'run', args: [request, toolCallId] }, signal),
    // Group backups search Apple Maps on the phone (MapKit), not through the relay.
    searchApplePlaces: (request, toolCallId, signal) => call('port', { target: 'places', method: 'searchApple', args: [request, toolCallId] }, signal),
    // Home, ledger and trip chats run their tools as repl scripts in the app's QuickJS sandbox.
    code: {
      run: async (request, hostCall, signal) => {
        const id = ++codeRuns;
        codeHosts.set(id, hostCall);
        try { return await call('runCode', { id, request }, signal); } finally { codeHosts.delete(id); }
      },
      close: session => { call('closeCode', { session }).catch(() => {}); },
    } };
  if (harness?.relay) {
    const relay = harness.relay;
    host.stream = (kind, fetch) => createRelayStream(relay, fetch, kind);
    if (harness.memoryEnabled) host.routeMemory = (message, signal) => call('port', { target: 'memory', method: 'route', args: [message] }, signal);
  }
  const credentials = { model: harness!.model, apiKey: harness!.apiKey, env: input.request.env };
  const finish = (value: unknown) => native.nativeFinish(runId, JSON.stringify(value));
  const fail = (error: unknown) => finish({ status: 'failed', error: error instanceof Error ? error.message : String(error) });
  if (input.entry === 'turn') {
    const turn = runTurn(host, { ...input.request, ...credentials } as Parameters<typeof runTurn>[1]);
    running = turn;
    turn.result.then(finish, fail);
  } else if (input.entry === 'ledgerForm') {
    const form = assistLedgerForm(host, { ...input.request, ...credentials } as Parameters<typeof assistLedgerForm>[1]);
    running = form;
    form.result.then(value => finish({ ...value.result, history: value.history }), fail);
  } else if (input.entry === 'groupTurn') {
    // A group run has no chat of its own on the phone: it reads the group's recent messages and posts what it wrote, so it runs in a capsule.
    const request = input.request as GroupCapsuleInput & { runId: string; triggerId: string; ledgerId: string };
    const capsule = openCapsule(groupCapsule(request));
    const turn = runTurn({ ...host, store: capsule.store, reader: capsule.reader }, {
      runId: request.runId, conversationId: request.conversationId, scope: { kind: 'group', ledgerId: request.ledgerId, defaultTargetId: null }, recover: true, ...credentials,
    });
    running = turn;
    turn.result.then(result => finish({
      ...result, rows: result.status === 'complete' ? groupReply(capsule.store, request.runId, credentials.env.locale) : [], memoryJobs: capsule.store.jobs,
    }), fail);
  } else if (input.entry === 'memoryJobs') {
    // The relay answers Jev with its own model and key; the phone only names where to send it and signs in with its session.
    const jev = { model: 'relay', baseUrl: String(input.request.jevBaseUrl), apiKey: harness!.relay?.token ?? '' };
    const result = processMemoryJobs(host, { ...credentials, jev }).then(() => ({ status: 'complete' as const }));
    // Each job has its own Jev and model timeouts; a job already sent finishes, and the next launch picks up the rest.
    running = { result, abort: () => {} };
    result.then(finish, fail);
  } else {
    fail('Unknown harness entry');
  }
}

export function run(runId: string, inputJSON: string) {
  if (harness && !closed) return runHarness(runId, JSON.parse(inputJSON));
  if (!session || closed) throw new Error('Runtime unavailable');
  session.run(runId, inputJSON ? JSON.parse(inputJSON) : undefined).then(
    result => native.nativeFinish(runId, JSON.stringify(result)),
    error => native.nativeFinish(runId, JSON.stringify({ status: 'failed', error: String(error) })),
  );
}
// Swift asks for one host call while a repl script waits for it on its own thread.
export function codeCall(run: number, callId: number, name: string, argumentsJSON: string) {
  const reply = (ok: boolean, text: string) => { call('codeReply', { callId, ok, reply: text }).catch(() => {}); };
  const hostCall = codeHosts.get(run);
  if (!hostCall) return reply(false, 'The script is no longer running.');
  hostCall(name, argumentsJSON).then(text => reply(true, text), error => reply(false, error instanceof Error ? error.message : String(error)));
}
export function abort(runId: string) { session?.abort(runId); running?.abort(); }
export function dispose() {
  closed = true;
  session?.dispose();
  cancelHTTP(); clearTimers();
  for (const id of [...calls.keys()]) {
    native.nativeCancelCall(id); settle(id, false, JSON.stringify('Runtime closed'));
  }
  session = undefined;
}
