import { validateToolArguments, type JsonObject, type TSchema } from '@earendil-works/pi-ai';
import { createAgentSession, ExecutionLocationRequired, FatalHostError, type RunResult, type SessionEvent, type StoredMessage } from './agent/session.ts';
import type { StreamFn } from '@earendil-works/pi-agent-core';
import type { RelayKind } from './agent/relay.ts';
import { type AiModel, hasWebSearch } from './agent/modelsRuntime.ts';
import { configurationKey, type ModelConfig } from './configuration.ts';
import { type CompactionPlan, compactionPlan, CONTEXT_TOKEN_CAP } from './context/compaction.ts';
import { type ChatScope, chatMiddleware, ledgerMiddleware } from './context/middlewares.ts';
import { freshPosition, locationMiddleware, locationText, parseUserLocation, type UserLocation } from './context/location.ts';
import { compactionHistory, prepareContext } from './context/pipeline.ts';
import { localTime, userContext, withSentAt } from './context/tags.ts';
import { graphemeCount, trimSwift } from './foundation.ts';
import { newEntityId } from './ids.ts';
import { prepareMemory } from './memory/context.ts';
import { aboutUser, type MemoryUse, memoryUsage, type MemoryView } from './memory/inject.ts';
import { type JevCall, type JevConfig, JevError, JEV_LIMITS } from './jev.ts';
import { classify, type JevMessage, type Routing } from './memory/jev.ts';
import { operatorInput, parseOps, relatedMemories } from './memory/operator.ts';
import { receiptContext } from './ledger/context.ts';
import type { Env, HarnessStore, LedgerReader, SnapshotEntry } from './ports.ts';
import { chatSystemPrompt } from './prompts/chat.ts';
import { compactionInstruction, compactionLimits } from './prompts/compaction.ts';
import { type LedgerFormDraft, ledgerFormInput, ledgerFormPrompt, ledgerFormTool } from './prompts/ledgerForm.ts';
import { expenseFormPrompt, expenseFormTool, receiptInput, receiptPrompt, receiptSchema, receiptTool } from './prompts/receipt.ts';
import { memoryOperatorLimits, memoryOperatorPrompt } from './prompts/memory.ts';
import { type PlanFormDraft, type PlanTrip, planFormInput, planFormPrompt, planFormTool } from './prompts/planForm.ts';
import { ledgerSchema, planSchema, type ToolDefinition, toolDefinitions } from './tools/definitions/index.ts';
import { chatHistory, historyArguments } from './tools/history.ts';
import { calculate } from './tools/calculate.ts';
import { queryExpenses, getExpense } from './tools/expenses.ts';
import { readResult } from './tools/readResult.ts';
import { type NearbyArguments, nearbyBackend, nearbyRequest, type NearbyRequest, nearbyResult, parseNearbyResponse } from './tools/nearby.ts';
import { decodeLedgerProposal, decodePlanDraft, decodeReceiptExpense, validateTool } from './tools/validate.ts';

export interface HarnessHost {
  executionLocation?: 'client' | 'server';
  cloudEnabled?: boolean;
  /** UTF-8 SHA-256 as lowercase hex; hosts may accelerate snapshot hashing. */
  sha256?(text: string): string;
  store: HarnessStore;
  reader: LedgerReader;
  fetch: typeof globalThis.fetch;
  stream?(kind: RelayKind, fetch: typeof globalThis.fetch): StreamFn;
  routeMemory?(message: JevMessage, signal: AbortSignal): Promise<Routing>;
  emit(event: SessionEvent | { type: 'ledger_draft' | 'plan_draft' | 'receipt_draft' | 'expense_draft'; draft: unknown } | { type: 'compaction_start' | 'compaction_end' }
    | { type: 'memory_used'; memories: MemoryUse[] }): void | Promise<void>;
  usage?(record: UsageRecord): void | Promise<void>;
  memoryError?(error: unknown): void;
  memoryQueued?(): void;
  memoryCommitted?(runId: string): void;
  requestLocation?(toolCallId: string, signal: AbortSignal): Promise<UserLocation>;
  searchNearby?(request: NearbyRequest, toolCallId: string, signal: AbortSignal): Promise<unknown>;
}

export type UsageKind = 'turn' | 'memory' | 'jev' | 'compaction' | 'ledgerForm' | 'planForm' | 'receipt' | 'expenseForm';

type RequestUsage = { input: number; cacheRead: number; cacheWrite: number };

export interface UsageRecord {
  kind: UsageKind;
  runId: string | null;
  usage: RequestUsage & { output: number };
  request: RequestUsage;
  searches: number;
  cold: boolean;
  cost: number | null;
  ttftMs: number | null;
  durationMs: number | null;
  prompt?: string;
  response?: string;
}

const tokens = ({ input, cacheRead, cacheWrite }: RequestUsage) => input + cacheRead + cacheWrite;

export function usageLine({ kind, runId, usage, request, searches, cold, ttftMs, durationMs }: UsageRecord): string {
  const hit = tokens(request) ? `${(request.cacheRead / tokens(request) * 100).toFixed(1)}%` : '-';
  const search = searches ? ` search=${searches} +${tokens(usage) - tokens(request)}` : '';
  const timing = ttftMs === null || durationMs === null ? '' : ` ttft=${ttftMs}ms dur=${durationMs}ms`;
  return `usage ${kind} ${runId ?? '-'} in=${request.input} read=${request.cacheRead} write=${request.cacheWrite} out=${usage.output} hit=${hit}${search}${cold ? ' cold' : ''}${timing}`;
}

function usageReporter(host: HarnessHost, kind: UsageKind, runId: string | null, cold = () => false) {
  let body: string | undefined;
  return {
    fetch: ((input, init) => {
      if (typeof init?.body === 'string') body = init.body;
      return host.fetch(input, init);
    }) as typeof globalThis.fetch,
    report: (event: SessionEvent) => {
      if (event.type !== 'message_end' || event.entry.message.role !== 'assistant') return;
      const prompt = body;
      body = undefined;
      return reportUsage(host, kind, runId, event.entry, cold, prompt);
    },
  };
}

async function reportUsage(host: HarnessHost, kind: UsageKind, runId: string | null, entry: StoredMessage, cold: () => boolean, prompt?: string) {
  if (!host.usage) return;
  const raw = (entry.message as { usage?: Partial<UsageRecord['usage'] & { request: RequestUsage; searches: number; costUsd: number | null; ttftMs: number | null; durationMs: number | null }> }).usage ?? {};
  const usage = { input: raw.input ?? 0, cacheRead: raw.cacheRead ?? 0, cacheWrite: raw.cacheWrite ?? 0, output: raw.output ?? 0 };
  const request = raw.request ?? { input: usage.input, cacheRead: usage.cacheRead, cacheWrite: usage.cacheWrite };
  await host.usage({ kind, runId, usage, request, searches: raw.searches ?? 0, cold: cold(),
    cost: raw.costUsd ?? null, ttftMs: raw.ttftMs ?? null, durationMs: raw.durationMs ?? null, prompt,
    response: JSON.stringify((entry.message as { content?: unknown }).content ?? []) });
}

export interface Credentials {
  model: ModelConfig;
  apiKey: string;
  env: Env;
}

export interface TurnRequest extends Credentials {
  location?: UserLocation;
  runId: string;
  conversationId: string;
  scope: ChatScope;
  recover: boolean;
  memory?: { jev: JevConfig };
}

function jevCall(host: HarnessHost, runId: string, config: JevConfig): JevCall {
  return {
    fetch: host.fetch, config,
    onTokens: async input => {
      const usage = { input, cacheRead: 0, cacheWrite: 0 };
      await host.usage?.({ kind: 'jev', runId, usage: { ...usage, output: 0 }, request: usage, searches: 0, cold: false, cost: null, ttftMs: null, durationMs: null });
    },
  };
}

export interface Running<T> {
  result: Promise<T>;
  abort(): void;
}

const COMPACTION_INVALID = 'compactionInvalid';

async function promptOnce(host: HarnessHost, credentials: Credentials, options: {
  conversationId: string; systemPrompt: string; maxTokens: number; timeoutMs: number; input: string; signal: AbortSignal;
  usage: { kind: UsageKind; runId: string };
}): Promise<string> {
  const usage = usageReporter(host, options.usage.kind, options.usage.runId);
  const session = createAgentSession({
    conversationId: options.conversationId, systemPrompt: options.systemPrompt,
    model: { ...credentials.model, maxTokens: options.maxTokens } as AiModel, apiKey: credentials.apiKey, tools: [], timeoutMs: options.timeoutMs,
  }, {
    fetch: usage.fetch,
    stream: host.stream?.('compaction', usage.fetch),
    checkpoint: async () => {},
    executeTool: async () => { throw new FatalHostError('No tools'); },
    onEvent: usage.report,
  });
  const runId = newEntityId();
  const abort = () => session.abort(runId);
  options.signal.addEventListener('abort', abort, { once: true });
  try {
    const result = await session.run(runId, { id: `${runId}:input`, message: { role: 'user', content: [{ type: 'text', text: options.input }], timestamp: credentials.env.now } });
    if (result.status !== 'complete') throw new Error(result.status === 'failed' ? result.error : 'Aborted');
    const last = session.messages.at(-1)?.message;
    if (last?.role !== 'assistant' || last.content.some(block => block.type === 'toolCall')) throw new Error('invalidResult');
    return last.content.flatMap(block => (block.type === 'text' ? [block.text] : [])).join('');
  } finally {
    options.signal.removeEventListener('abort', abort);
    session.dispose();
  }
}

async function compress(host: HarnessHost, request: TurnRequest, plan: CompactionPlan, prefix: { systemPrompt: string; entries: SnapshotEntry[] },
  tools: ToolDefinition[], signal: AbortSignal): Promise<string> {
  const usage = usageReporter(host, 'compaction', request.runId);
  const session = createAgentSession({
    conversationId: request.conversationId, systemPrompt: prefix.systemPrompt, history: prefix.entries as unknown as StoredMessage[], tools,
    model: { ...request.model, maxTokens: compactionLimits.maxTokens } as AiModel, apiKey: request.apiKey, timeoutMs: compactionLimits.timeoutMs,
  }, {
    fetch: usage.fetch,
    stream: host.stream?.('compaction', usage.fetch),
    checkpoint: async () => {},
    executeTool: async () => { throw new FatalHostError('No tools while compacting'); },
    onEvent: usage.report,
  });
  const runId = newEntityId();
  const abort = () => session.abort(runId);
  signal.addEventListener('abort', abort, { once: true });
  try {
    const text = compactionInstruction(localTime(plan.keptFrom, request.env.timeZone));
    const result = await session.run(runId, { id: `${runId}:compaction`, message: { role: 'user', content: [{ type: 'text', text }], timestamp: request.env.now } });
    if (signal.aborted) throw new Error('Aborted');
    const last = session.messages.at(-1)?.message;
    if (result.status !== 'complete' || last?.role !== 'assistant' || last.content.some(block => block.type === 'toolCall')) throw new Error(COMPACTION_INVALID);
    const output = last.content.flatMap(block => (block.type === 'text' ? [block.text] : [])).join('');
    const summary = trimSwift(/<summary>([\s\S]*?)<\/summary>/.exec(output)?.[1] ?? output, 'whitespacesAndNewlines');
    if (!summary || graphemeCount(summary) > 8000) throw new Error(COMPACTION_INVALID);
    return summary;
  } finally {
    signal.removeEventListener('abort', abort);
    session.dispose();
  }
}

export function runTurn(host: HarnessHost, request: TurnRequest): Running<RunResult> {
  const controller = new AbortController();
  let session: ReturnType<typeof createAgentSession> | undefined;
  const { store, reader } = host;
  const { runId, conversationId, scope, env } = request;
  const context = { reader, env, conversationId };
  let locationRequest: Promise<UserLocation> | undefined;
  let nearbySearched = false;
  let tools: ToolDefinition[] = [];
  const resolve = async (name: string, args: unknown, toolCallId: string, messageId: string) => {
    const tool = tools.find(tool => tool.name === name);
    if (!tool) return { error: 'This tool is not available in the current chat.' };
    try { validateToolArguments({ ...tool, parameters: tool.parameters as TSchema }, { type: 'toolCall', id: toolCallId, name, arguments: args as JsonObject }); }
    catch (error) { return { error: error instanceof Error ? error.message : 'Invalid tool arguments.' }; }
    const operation = name === 'search_chat_history' ? 'search' : name === 'read_chat_history' ? 'read' : null;
    if (operation) {
      const validation = await readResult(() => historyArguments(operation, args));
      if ('error' in validation) return validation;
    }
    if (name === 'get_current_location' && (!args || typeof args !== 'object' || Array.isArray(args) || Object.keys(args).length)) return { error: 'This tool does not accept arguments.' };
    if (name === 'search_nearby_places') {
      try { nearbyBackend(args as NearbyArguments); } catch (error) { return { error: (error as Error).message }; }
    }
    if (tool.execution !== 'either' && tool.execution !== (host.executionLocation ?? 'client')) {
      throw new ExecutionLocationRequired({ location: tool.execution, runId, messageId, toolCallId, toolName: name });
    }
    const queryContext = { ...context, ledgerId: scope.kind === 'ledger' ? scope.ledgerId : null, signal: controller.signal, sha256: host.sha256 };
    if (name === 'calculate') return readResult(() => calculate(args));
    if (name === 'query_expenses') return readResult(() => queryExpenses(args, queryContext));
    if (name === 'get_expense') return readResult(() => getExpense(args, queryContext));
    if (operation) return readResult(() => chatHistory(reader, runId, operation, args));
    if (name === 'search_nearby_places') return searchNearby(args as NearbyArguments, toolCallId);
    if (name !== 'get_current_location') return validateTool(name, args, context);
    locationRequest ??= host.requestLocation?.(toolCallId, controller.signal) ?? Promise.resolve({ status: 'unavailable' });
    return { text: locationText(parseUserLocation(await locationRequest), Date.now(), true) };
  };
  const searchNearby = async (args: NearbyArguments, toolCallId: string) => {
    if (nearbySearched) return { error: 'Only one nearby search per user message. Answer from the previous result.' };
    const shared = locationRequest ? await locationRequest.then(parseUserLocation).catch(() => null) : null;
    const now = Date.now();
    const center = (shared && freshPosition(shared, now)) ?? (request.location ? freshPosition(parseUserLocation(request.location), now) : null);
    if (!center) return { error: 'No fresh location. Call get_current_location first, or ask the user for an area.' };
    if (!host.searchNearby) return { error: 'Nearby search is not available on this device.' };
    const nearby = nearbyRequest(args, center, env.locale);
    nearbySearched = true;
    let response;
    try { response = parseNearbyResponse(await host.searchNearby(nearby, toolCallId, controller.signal)); } catch (error) {
      if (controller.signal.aborted) throw error;
      return { error: 'The nearby search failed or returned an invalid result. Do not claim that no places exist.' };
    }
    return nearbyResult(nearby, response);
  };
  const result = (async (): Promise<RunResult> => {
    try {
      const ledger = scope.kind === 'ledger' && scope.ledgerId ? await reader.ledger(scope.ledgerId) : null;
      const kind = scope.kind === 'home' ? 'home' : ledger?.startsOn != null ? 'trip' : 'ledger';
      const conversation = kind === 'home' ? null : await reader.conversation(conversationId);
      const reference = conversation?.referenceConversationId != null && conversation.referenceUntil != null;
      const readOnly = ledger?.archivedAt != null;
      const systemPrompt = chatSystemPrompt(kind, hasWebSearch(request.model), reference, readOnly, host.cloudEnabled ?? false);
      tools = toolDefinitions(kind, reference, readOnly, host.cloudEnabled ?? false);
      if (request.recover) {
        for (const pending of await store.pendingCalls(conversationId)) {
          const saved = pending.committedResultJSON ? JSON.parse(pending.committedResultJSON) : null;
          const savedText = saved?.content.filter((block: { type: string }) => block.type === 'text').map((block: { text: string }) => block.text).join('\n');
          const outcome = saved ? (saved.isError ? { error: savedText } : { text: savedText })
            : await resolve(pending.name, JSON.parse(pending.arguments), pending.id, pending.assistantMessageId);
          await store.commitToolExecution({ conversationId, runId, assistantMessageId: pending.assistantMessageId, toolCallId: pending.id,
            name: pending.name, arguments: pending.arguments, outcome, recoveredRunId: runId });
        }
      }
      const memory: MemoryView | null = request.memory || host.routeMemory
        ? await prepareMemory(store, reader, request, request.memory ? jevCall(host, runId, request.memory.jev) : undefined,
          error => host.memoryError?.(error), () => host.memoryQueued?.(), host.routeMemory)
          .catch(() => null)
        : null;
      const user = (sessionId: string) => userContext(env, memory ? aboutUser(memory, sessionId) : []);
      const key = configurationKey(request.model, systemPrompt, tools);
      const plan = await compactionPlan(store, runId, env.now, Math.min(CONTEXT_TOKEN_CAP, request.model.contextWindow));
      const prefix = plan ? await compactionHistory(store, runId, { systemPrompt, userContext: user(''), timeZone: env.timeZone }) : null;
      let compaction;
      if (plan && prefix) {
        await host.emit({ type: 'compaction_start' });
        compaction = { plan, summary: await compress(host, request, plan, prefix, tools, controller.signal), evaluatedAt: env.now };
      }
      if (controller.signal.aborted) return { status: 'aborted' };
      const resumedContext = request.recover ? await store.loadContext(runId, false) : null;
      const tail = resumedContext?.entries.at(-1);
      const afterTools = !!(tail && (await store.messages(conversationId, [tail.id]))[0]?.message.role === 'toolResult');
      const prepared = await prepareContext(store, {
        runId, afterTools, configurationKey: key, systemPrompt, userContext: user, timeZone: env.timeZone, compaction,
        middleware: afterTools ? [ledgerMiddleware(reader, env, scope, runId, memory)]
          : [...chatMiddleware(reader, env, scope, runId, memory), locationMiddleware(request.location, env.now, runId)], newId: () => newEntityId(env.now),
      });
      if (compaction) await host.emit({ type: 'compaction_end' });
      const used = memory ? memoryUsage(memory, prepared.sessionId) : [];
      if (used.length) await host.emit({ type: 'memory_used', memories: used });
      let coldStart = prepared.isNewSession;
      const usage = usageReporter(host, 'turn', runId, () => {
        const first = coldStart;
        coldStart = false;
        return first;
      });
      session = createAgentSession({
        conversationId, systemPrompt: prepared.systemPrompt, model: request.model as AiModel, apiKey: request.apiKey,
        history: prepared.entries as unknown as StoredMessage[], tools, hooks: ['prepareNextTurn'],
        messageOffset: prepared.messageCounter,
      }, {
        fetch: usage.fetch,
        stream: host.stream?.('turn', usage.fetch),
        checkpoint: (identity, entry) => store.checkpoint(identity.conversationId, identity.runId, entry.id, JSON.stringify(entry.message)),
        executeTool: async call => {
          let committed;
          try {
            const outcome = await resolve(call.name, call.arguments, call.toolCallId, call.messageId);
            committed = await store.commitToolExecution({ conversationId, runId, assistantMessageId: call.messageId, toolCallId: call.toolCallId,
              name: call.name, arguments: JSON.stringify(call.arguments), outcome });
          } catch (error) {
            if (error instanceof ExecutionLocationRequired) throw error;
            throw new FatalHostError(error instanceof Error ? error.message : String(error));
          }
          if (committed.isError) throw new Error(committed.errorMessage ?? 'Tool execution failed');
          const { content, details } = JSON.parse(committed.resultJSON);
          return { content, details };
        },
        hook: async () => {
          const next = await prepareContext(store, {
            runId, afterTools: true, configurationKey: key, systemPrompt, userContext: user, timeZone: env.timeZone,
            middleware: [], newId: () => newEntityId(env.now),
          });
          return { messages: next.entries.map(entry => entry.message) };
        },
        onEvent: async event => {
          await usage.report(event);
          await host.emit(event);
        },
      });
      if (controller.signal.aborted) return { status: 'aborted' };
      return await session.run(runId);
    } catch (error) {
      if (controller.signal.aborted) return { status: 'aborted' };
      if (error instanceof ExecutionLocationRequired) return { status: 'requires_execution_location', boundary: error.boundary };
      return { status: 'failed', error: error instanceof Error ? error.message : String(error) };
    } finally {
      session?.dispose();
    }
  })();
  return { result, abort: () => { controller.abort(); session?.abort(runId); } };
}

export async function processMemoryJobs(host: HarnessHost, credentials: Credentials & { jev: JevConfig }, options: { allowed?(): Promise<boolean> } = {}): Promise<void> {
  const { store } = host;
  for (let job = await store.nextMemoryJob(); job; job = await store.nextMemoryJob()) {
    if (options.allowed && !(await options.allowed())) {
      await store.skipMemoryJob(job.runId);
      continue;
    }
    try {
      const signal = AbortSignal.timeout(JEV_LIMITS.timeoutMs);
      const routed = await classify(jevCall(host, job.runId, credentials.jev), job, job.subjects, signal);
      const existing = relatedMemories(job, await store.memories(job.ledgerId));
      if (!routed.length && !existing.length) {
        await store.completeMemoryJob(job.runId, []);
        continue;
      }
      const output = await promptOnce(host, credentials, {
        conversationId: job.runId, systemPrompt: memoryOperatorPrompt, ...memoryOperatorLimits, input: operatorInput(job, routed, existing),
        signal: new AbortController().signal, usage: { kind: 'memory', runId: job.runId },
      });
      const ops = parseOps(output, job, routed, existing);
      await store.completeMemoryJob(job.runId, ops);
      if (ops.length) host.memoryCommitted?.(job.runId);
    } catch (error) {
      await store.failMemoryJob(job.runId, error instanceof JevError ? `jev ${error.status}` : error instanceof Error ? error.constructor.name : 'Error');
      host.memoryError?.(error);
      return;
    }
  }
}

function withUserContext(history: StoredMessage[], current: string, now: number): StoredMessage[] {
  const text = (entry: StoredMessage) => {
    const content = (entry.message as { content?: unknown }).content;
    return Array.isArray(content) && content[0]?.type === 'text' ? String(content[0].text) : '';
  };
  const sent = history.map(text).findLast(value => value.startsWith('<user_context'));
  if (sent?.replaceAll('user_context_update>', 'user_context>') === current) return history;
  const value = sent ? current.replaceAll('user_context>', 'user_context_update>') : current;
  return [...history, { id: `user_context:${now}`, message: { role: 'user', content: [{ type: 'text', text: value }], timestamp: now } } as StoredMessage];
}

export type FormKind = 'ledger' | 'plan' | 'receipt' | 'expense';

export interface LedgerFormRequest extends Credentials {
  kind?: FormKind;
  conversationId: string;
  knowsMe: boolean;
  form: LedgerFormDraft | PlanFormDraft | Record<string, unknown> | null;
  text: string;
  history: StoredMessage[];
  trip?: PlanTrip;
  ledgerId?: string;
  images?: { mimeType: string; data: string }[];
}

const FORMS = {
  ledger: { tool: ledgerFormTool, usage: 'ledgerForm', event: 'ledger_draft' },
  plan: { tool: planFormTool, usage: 'planForm', event: 'plan_draft' },
  receipt: { tool: receiptTool, usage: 'receipt', event: 'receipt_draft' },
  expense: { tool: expenseFormTool, usage: 'expenseForm', event: 'expense_draft' },
} as const;

export function formToolDefinitions(kind: FormKind, trip = false) {
  const schema = kind === 'plan' ? planSchema : kind === 'ledger' ? ledgerSchema : receiptSchema(trip);
  const { tool } = FORMS[kind];
  return [{ name: tool.name, description: tool.description, parameters: schema as Record<string, unknown> }];
}

async function formRun(host: HarnessHost, request: LedgerFormRequest) {
  const kind = request.kind ?? 'ledger';
  if (kind === 'plan') {
    return { trip: false, decode: decodePlanDraft, prompt: planFormPrompt(request.trip), input: planFormInput(request.form as PlanFormDraft, request.text) };
  }
  if (kind === 'ledger') {
    return { trip: false, decode: decodeLedgerProposal, prompt: ledgerFormPrompt(request.knowsMe), input: ledgerFormInput(request.form as LedgerFormDraft, request.text) };
  }
  const ledgerId = request.ledgerId ?? '';
  const context = await receiptContext(host.reader, request.env, ledgerId);
  const validation = { reader: host.reader, env: request.env, conversationId: request.conversationId };
  return {
    trip: context.trip,
    decode: (args: unknown) => decodeReceiptExpense(args, ledgerId, validation),
    prompt: kind === 'receipt' ? receiptPrompt(context.trip) : expenseFormPrompt(context.trip),
    input: receiptInput(context.text, kind === 'expense' ? request.form as Record<string, unknown> : null, request.text),
  };
}

export function assistLedgerForm(host: HarnessHost, request: LedgerFormRequest): Running<{ result: RunResult; history: StoredMessage[] }> {
  const { env } = request;
  const kind = request.kind ?? 'ledger';
  const form = FORMS[kind];
  const usage = usageReporter(host, form.usage, null);
  const runId = newEntityId(env.now);
  const images = (request.images ?? []).map(image => ({ type: 'image' as const, mimeType: image.mimeType, data: image.data }));
  let abort = () => { abort = () => {}; aborted = true; };
  let aborted = false;
  const result = (async () => {
    const run = await formRun(host, request);
    const session = createAgentSession({
      conversationId: request.conversationId,
      systemPrompt: run.prompt,
      model: request.model as AiModel, apiKey: request.apiKey, history: withUserContext(request.history, userContext(env), env.now),
      tools: formToolDefinitions(kind, run.trip).map(definition => ({ ...definition, label: form.tool.label, parameters: definition.parameters as never })),
    }, {
      fetch: usage.fetch,
      stream: host.stream?.(form.usage, usage.fetch),
      checkpoint: async () => {},
      executeTool: async call => {
        let draft;
        try { draft = await run.decode(call.arguments); } catch (error) { throw new Error((error as Error).message); }
        await host.emit({ type: form.event, draft });
        return { content: [{ type: 'text', text: form.tool.resultText }], details: {} };
      },
      onEvent: async event => {
        await usage.report(event);
        await host.emit(event);
      },
    });
    if (aborted) throw new Error('Aborted');
    abort = () => session.abort(runId);
    const input = withSentAt({ role: 'user', content: [{ type: 'text', text: run.input }, ...images], timestamp: env.now }, env.timeZone);
    const outcome = await session.run(runId, { id: `${runId}:input`, message: input as never });
    const history = session.messages;
    session.dispose();
    return { result: outcome, history };
  })();
  return { result, abort: () => abort() };
}
