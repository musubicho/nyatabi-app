import { createAgentSession, FatalHostError, type RunResult, type SessionEvent, type StoredMessage } from './agent/session.ts';
import type { AiModel } from './agent/modelsRuntime.ts';
import { configurationKey, type ModelConfig } from './configuration.ts';
import { compactionPlan } from './context/compaction.ts';
import { type ChatScope, chatMiddleware, memoryMiddleware } from './context/middlewares.ts';
import { prepareContext } from './context/pipeline.ts';
import { formatNumericDate } from './format.ts';
import { graphemeCount, trimSwift } from './foundation.ts';
import { newEntityId } from './ids.ts';
import { memoryInput, mightHoldMemory, parseCandidates } from './memory.ts';
import type { Env, HarnessStore, LedgerReader } from './ports.ts';
import { chatSystemPrompt } from './prompts/chat.ts';
import { compactionLimits, compactionPrompt } from './prompts/compaction.ts';
import { type LedgerFormDraft, ledgerFormInput, ledgerFormPrompt, ledgerFormTool } from './prompts/ledgerForm.ts';
import { memoryLimits, memoryPrompt } from './prompts/memory.ts';
import { type PlanFormDraft, type PlanTrip, planFormInput, planFormPrompt, planFormTool } from './prompts/planForm.ts';
import { ledgerSchema, planSchema, toolDefinitions } from './tools/definitions.ts';
import { decodeLedgerProposal, decodePlanDraft, validateTool } from './tools/validate.ts';

export interface HarnessHost {
  store: HarnessStore;
  reader: LedgerReader;
  fetch: typeof globalThis.fetch;
  emit(event: SessionEvent | { type: 'ledger_draft' | 'plan_draft'; draft: unknown }): void | Promise<void>;
  usage?(record: UsageRecord): void | Promise<void>;
}

export type UsageKind = 'turn' | 'memory' | 'compaction' | 'ledgerForm' | 'planForm';

export interface UsageRecord {
  kind: UsageKind;
  runId: string | null;
  usage: { input: number; cacheRead: number; cacheWrite: number; output: number };
}

async function reportUsage(host: HarnessHost, kind: UsageKind, runId: string | null, event: SessionEvent) {
  if (!host.usage || event.type !== 'message_end' || event.entry.message.role !== 'assistant') return;
  const usage = (event.entry.message as { usage?: Partial<UsageRecord['usage']> }).usage ?? {};
  await host.usage({ kind, runId, usage: { input: usage.input ?? 0, cacheRead: usage.cacheRead ?? 0, cacheWrite: usage.cacheWrite ?? 0, output: usage.output ?? 0 } });
}

export interface Credentials {
  model: ModelConfig;
  apiKey: string;
  env: Env;
}

export interface TurnRequest extends Credentials {
  runId: string;
  conversationId: string;
  scope: ChatScope;
  recover: boolean;
}

export interface Running<T> {
  result: Promise<T>;
  abort(): void;
}

const COMPACTION_TOO_LARGE = '历史内容超出单次整理上限，原始记录已保留。';
const COMPACTION_INVALID = '历史整理未完成，请重试。原始记录已保留。';

async function promptOnce(host: HarnessHost, credentials: Credentials, options: {
  conversationId: string; systemPrompt: string; maxTokens: number; timeoutMs: number; input: string; signal: AbortSignal;
  usage: { kind: UsageKind; runId: string };
}): Promise<string> {
  const session = createAgentSession({
    conversationId: options.conversationId, systemPrompt: options.systemPrompt,
    model: { ...credentials.model, maxTokens: options.maxTokens } as AiModel, apiKey: credentials.apiKey, tools: [], timeoutMs: options.timeoutMs,
  }, {
    fetch: host.fetch,
    checkpoint: async () => {},
    executeTool: async () => { throw new FatalHostError('No tools'); },
    onEvent: event => reportUsage(host, options.usage.kind, options.usage.runId, event),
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

async function compress(host: HarnessHost, request: TurnRequest, input: string, signal: AbortSignal): Promise<string> {
  if (new TextEncoder().encode(input).length > 240_000) throw new Error(COMPACTION_TOO_LARGE);
  let text: string;
  try {
    text = await promptOnce(host, request, {
      conversationId: request.runId, systemPrompt: compactionPrompt, ...compactionLimits, input, signal, usage: { kind: 'compaction', runId: request.runId },
    });
  } catch (error) {
    if (signal.aborted) throw error;
    throw new Error(COMPACTION_INVALID);
  }
  let summary: unknown;
  try { summary = (JSON.parse(text) as { summary?: unknown }).summary; } catch { throw new Error(COMPACTION_INVALID); }
  if (typeof summary !== 'string' || !trimSwift(summary, 'whitespacesAndNewlines') || graphemeCount(summary) > 8000) throw new Error(COMPACTION_INVALID);
  return summary;
}

export function runTurn(host: HarnessHost, request: TurnRequest): Running<RunResult> {
  const controller = new AbortController();
  let session: ReturnType<typeof createAgentSession> | undefined;
  const { store, reader } = host;
  const { runId, conversationId, scope, env } = request;
  const context = { reader, env, conversationId };
  const result = (async (): Promise<RunResult> => {
    try {
      if (request.recover) {
        for (const pending of await store.pendingCalls(conversationId)) {
          const outcome = await validateTool(pending.name, JSON.parse(pending.arguments), context);
          await store.commitToolExecution({ conversationId, runId, assistantMessageId: pending.assistantMessageId, toolCallId: pending.id,
            name: pending.name, arguments: pending.arguments, outcome, recoveredRunId: runId });
        }
      }
      const systemPrompt = chatSystemPrompt(scope.kind);
      const tools = toolDefinitions(scope.kind);
      const key = configurationKey(request.model, systemPrompt, tools);
      const plan = await compactionPlan(store, runId, env.now);
      const compaction = plan ? { plan, summary: await compress(host, request, plan.input, controller.signal), evaluatedAt: env.now } : undefined;
      if (controller.signal.aborted) return { status: 'aborted' };
      const prepared = await prepareContext(store, {
        runId, afterTools: false, configurationKey: key, systemPrompt, compaction,
        middleware: chatMiddleware(store, reader, env, scope, runId), newId: () => newEntityId(env.now),
      });
      session = createAgentSession({
        conversationId, systemPrompt: prepared.systemPrompt, model: request.model as AiModel, apiKey: request.apiKey,
        history: prepared.entries as unknown as StoredMessage[], tools, hooks: ['prepareNextTurn'],
      }, {
        fetch: host.fetch,
        checkpoint: (identity, entry) => store.checkpoint(identity.conversationId, identity.runId, entry.id, JSON.stringify(entry.message)),
        executeTool: async call => {
          let committed;
          try {
            const outcome = await validateTool(call.name, call.arguments, context);
            committed = await store.commitToolExecution({ conversationId, runId, assistantMessageId: call.messageId, toolCallId: call.toolCallId,
              name: call.name, arguments: JSON.stringify(call.arguments), outcome });
          } catch (error) {
            throw new FatalHostError(error instanceof Error ? error.message : String(error));
          }
          if (committed.isError) throw new Error(committed.errorMessage ?? '工具执行失败');
          const { content, details } = JSON.parse(committed.resultJSON);
          return { content, details };
        },
        hook: async () => {
          const next = await prepareContext(store, {
            runId, afterTools: true, configurationKey: key, systemPrompt,
            middleware: [memoryMiddleware(store, reader)], newId: () => newEntityId(env.now),
          });
          return { messages: next.entries.map(entry => entry.message) };
        },
        onEvent: async event => {
          await reportUsage(host, 'turn', runId, event);
          await host.emit(event);
        },
      });
      if (controller.signal.aborted) return { status: 'aborted' };
      return await session.run(runId);
    } catch (error) {
      if (controller.signal.aborted) return { status: 'aborted' };
      return { status: 'failed', error: error instanceof Error ? error.message : String(error) };
    } finally {
      session?.dispose();
    }
  })();
  return { result, abort: () => { controller.abort(); session?.abort(runId); } };
}

export async function extractMemories(host: HarnessHost, credentials: Credentials): Promise<void> {
  const signal = new AbortController().signal;
  for (let job = await host.store.nextMemoryJob(); job; job = await host.store.nextMemoryJob()) {
    try {
      if (!mightHoldMemory(job.text)) {
        await host.store.completeMemoryJob(job.runId, []);
        continue;
      }
      const input = memoryInput(job, await host.store.memories(job.ledgerId));
      const output = await promptOnce(host, credentials, {
        conversationId: job.runId, systemPrompt: memoryPrompt, ...memoryLimits, input, signal, usage: { kind: 'memory', runId: job.runId },
      });
      await host.store.completeMemoryJob(job.runId, parseCandidates(output, job));
    } catch (error) {
      await host.store.failMemoryJob(job.runId, error instanceof Error ? error.constructor.name : 'Error');
      return;
    }
  }
}

export interface LedgerFormRequest extends Credentials {
  kind?: 'ledger' | 'plan';
  conversationId: string;
  knowsMe: boolean;
  form: LedgerFormDraft | PlanFormDraft;
  text: string;
  history: StoredMessage[];
  trip?: PlanTrip;
  images?: { mimeType: string; data: string }[];
}

export function assistLedgerForm(host: HarnessHost, request: LedgerFormRequest): Running<{ result: RunResult; history: StoredMessage[] }> {
  const { env } = request;
  const date = formatNumericDate(env.now, env.timeZone, env.locale);
  const form = request.kind === 'plan'
    ? { tool: planFormTool, schema: planSchema, usage: 'planForm' as const, event: 'plan_draft' as const, decode: decodePlanDraft,
        prompt: planFormPrompt(date, request.trip), input: planFormInput(request.form as PlanFormDraft, request.text) }
    : { tool: ledgerFormTool, schema: ledgerSchema, usage: 'ledgerForm' as const, event: 'ledger_draft' as const, decode: decodeLedgerProposal,
        prompt: ledgerFormPrompt(request.knowsMe, date), input: ledgerFormInput(request.form as LedgerFormDraft, request.text) };
  const session = createAgentSession({
    conversationId: request.conversationId,
    systemPrompt: form.prompt,
    model: request.model as AiModel, apiKey: request.apiKey, history: request.history,
    tools: [{ name: form.tool.name, label: form.tool.label, description: form.tool.description, parameters: form.schema as never }],
  }, {
    fetch: host.fetch,
    checkpoint: async () => {},
    executeTool: async call => {
      let draft;
      try { draft = form.decode(call.arguments); } catch (error) { throw new Error((error as Error).message); }
      await host.emit({ type: form.event, draft });
      return { content: [{ type: 'text', text: form.tool.resultText }], details: {} };
    },
    onEvent: async event => {
      await reportUsage(host, form.usage, null, event);
      await host.emit(event);
    },
  });
  const runId = newEntityId(env.now);
  const images = (request.images ?? []).map(image => ({ type: 'image' as const, mimeType: image.mimeType, data: image.data }));
  const result = (async () => {
    const outcome = await session.run(runId, { id: `${runId}:input`, message: { role: 'user', content: [{ type: 'text', text: form.input }, ...images], timestamp: env.now } });
    const history = session.messages;
    session.dispose();
    return { result: outcome, history };
  })();
  return { result, abort: () => session.abort(runId) };
}
