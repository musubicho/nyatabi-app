import type { AgentMessage, AgentTool, AgentToolResult, AgentContext, ToolExecutionMode, BeforeToolCallResult, ThinkingLevel, StreamFn } from '@earendil-works/pi-agent-core';
import type { AssistantMessage, TSchema, UserMessage } from '@earendil-works/pi-ai';
import { createInitialSystemMessage, getCurrentSystemPrompt, toToolDeclaration } from '@earendil-works/pi-ai/utils/transcript';
import { createAgentSession as createTurnSession } from './agentSession.ts';
import { draftArguments, type JsonSchema } from './draft.ts';
import { LOBEHUB_API } from './lobehub.ts';
import { createRuntimeStreamFn, type AiModel } from './modelsRuntime.ts';
import { SegmentBuffer } from './segments.ts';
import { timed } from './timing.ts';

export interface StoredMessage {
  id: string;
  message: AgentMessage;
}

export interface RunIdentity {
  conversationId: string;
  runId: string;
}

export interface ExecutionBoundary {
  location: 'client' | 'server'; runId: string; messageId: string; toolCallId: string; toolName: string;
}
export type RunResult = { status: 'complete' | 'aborted' } | { status: 'failed'; error: string }
  | { status: 'requires_execution_location'; boundary: ExecutionBoundary };

export type SessionEvent = RunIdentity & (
  | { type: 'message_start' | 'message_end'; entry: StoredMessage }
  | { type: 'segment'; messageId: string; index: number; text: string }
  | { type: 'tool_draft'; messageId: string; index: number; toolCallId?: string; name: string; arguments: unknown }
  | { type: 'tool_start'; messageId: string; toolCallId: string; name: string; arguments: unknown }
  | { type: 'tool_end'; messageId: string; toolCallId: string; result: unknown; isError: boolean }
  | { type: 'settled'; result: RunResult }
  | { type: 'retry' }
);

export type HookName = 'transformContext' | 'beforeToolCall' | 'afterToolCall' | 'shouldStopAfterTurn' | 'prepareNextTurn';
export interface HookRequest extends RunIdentity {
  name: HookName;
  context: RunIdentity & { systemPrompt: string; messages: AgentMessage[] };
  call?: RunIdentity & { messageId: string; toolCallId: string; name: string; arguments: unknown };
  outcome?: { result: AgentToolResult<unknown>; isError: boolean };
  message?: AgentMessage;
  toolResults?: AgentMessage[];
}
export class FatalHostError extends Error {}
export class ExecutionLocationRequired extends FatalHostError {
  readonly boundary: ExecutionBoundary;
  constructor(boundary: ExecutionBoundary) { super('Execution location change required'); this.boundary = boundary; }
}

export interface SessionHost {
  fetch: typeof globalThis.fetch;
  stream?: StreamFn;
  hook?(request: HookRequest, signal?: AbortSignal): Promise<unknown>;
  /** Resolve only after a durable, idempotent upsert by conversationId + entry.id. */
  checkpoint(identity: RunIdentity, entry: StoredMessage): Promise<void>;
  /** Commit side effects and their replayable result atomically before resolving. */
  executeTool(call: RunIdentity & {
    messageId: string; toolCallId: string; name: string; arguments: unknown;
  }, signal: AbortSignal): Promise<AgentToolResult<unknown>>;
  onEvent(event: SessionEvent): void | Promise<void>;
}

export interface SessionConfig {
  conversationId: string;
  systemPrompt: string;
  model: AiModel;
  apiKey: string;
  history?: StoredMessage[];
  tools: { name: string; label: string; description: string; parameters: TSchema }[];
  timeoutMs?: number;
  hooks?: HookName[];
  toolExecution?: ToolExecutionMode;
  messageOffset?: number;
}

/** One conversation, one active run. Swift supplies Web API globals before loading this bundle. */
export function createAgentSession(config: SessionConfig, host: SessionHost) {
  if (!config.conversationId || !config.apiKey) throw new Error('Missing conversation or API key');
  if (!['anthropic-messages', 'openai-completions', LOBEHUB_API].includes(config.model.api)) {
    throw new Error('Unsupported model API');
  }
  const url = new URL(config.model.baseUrl);
  if (!['https:', 'http:'].includes(url.protocol) || url.username || url.password) {
    throw new Error('Invalid provider URL');
  }
  if (config.hooks?.length && !host.hook) throw new Error('Missing hook host');
  const history = structuredClone(config.history ?? []);
  const ids = new Set(history.map(entry => entry.id));
  if (ids.size !== history.length || history.some(entry => !entry.id)) throw new Error('Invalid message IDs');
  let active: { identity: RunIdentity; aborted: boolean; failure?: string; boundary?: ExecutionBoundary; counter: number } | undefined;
  let currentMessageId = '';
  let assistantMessageId = '';
  let inputId: string | undefined;
  let closed = false;

  const tools: AgentTool[] = config.tools.map(tool => ({
    ...tool,
    execute: async (toolCallId, args, signal) => {
      if (!active || active.failure || active.aborted || !signal || signal.aborted) {
        throw new Error('Run is not active');
      }
      try {
        const original = history.find(entry => entry.id === assistantMessageId)?.message;
        const call = original?.role === 'assistant' ? original.content.find(block => block.type === 'toolCall' && block.id === toolCallId) : undefined;
        return await host.executeTool({
          ...active.identity, messageId: assistantMessageId, toolCallId,
          name: tool.name, arguments: structuredClone(call?.type === 'toolCall' ? call.arguments : args),
        }, signal);
      } catch (error) {
        if (error instanceof FatalHostError) {
          active.failure = error.message;
          if (error instanceof ExecutionLocationRequired) active.boundary = error.boundary;
          turnSession.abort();
        }
        throw error;
      }
    },
  }));
  const declarations = tools.map(toToolDeclaration);
  // pi carries the prompt and tool declarations as a leading system message. Stores and hosts never see it:
  // it is rebuilt from the configuration here, so pi finds no tool changes to declare mid-run.
  function withSystem(messages: AgentMessage[], systemPrompt: string): AgentMessage[] {
    const system = createInitialSystemMessage(systemPrompt, declarations);
    const rest = withoutSystem(messages);
    return system ? [system, ...rest] : rest;
  }
  function withoutSystem(messages: AgentMessage[]): AgentMessage[] {
    return messages.filter(message => message.role !== 'system');
  }
  function context(value: AgentContext): HookRequest['context'] {
    if (!active) throw new Error('Run is not active');
    return { ...active.identity, systemPrompt: getCurrentSystemPrompt(value.messages), messages: structuredClone(withoutSystem(value.messages)) };
  }
  function toolCall(name: string, id: string, args: unknown): NonNullable<HookRequest['call']> {
    if (!active) throw new Error('Run is not active');
    return { ...active.identity, messageId: assistantMessageId, toolCallId: id, name, arguments: structuredClone(args) };
  }
  async function hook(name: HookName, payload: Omit<HookRequest, keyof RunIdentity | 'name'>, signal?: AbortSignal): Promise<any> {
    if (!active || active.failure || active.aborted || signal?.aborted) throw new Error('Run is not active');
    try {
      return await host.hook!({ ...active.identity, name, ...payload }, signal);
    } catch (error) {
      // Hook failures are host failures, never provider retry candidates or recoverable tool errors.
      if (!active.aborted && !signal?.aborted) active.failure = error instanceof Error ? error.message : String(error);
      turnSession.abort();
      throw error;
    }
  }
  const enabled = new Set(config.hooks);
  const turnSession = createTurnSession({
    sessionId: config.conversationId,
    toolExecution: config.toolExecution ?? 'sequential',
    transformContext: enabled.has('transformContext') ? async (messages, signal) =>
      withSystem(await hook('transformContext', { context: context({ messages }) }, signal), getCurrentSystemPrompt(messages)) : undefined,
    beforeToolCall: enabled.has('beforeToolCall') ? async (ctx, signal) =>
      (await hook('beforeToolCall', { context: context(ctx.context), call: toolCall(ctx.toolCall.name, ctx.toolCall.id, ctx.args) }, signal)) as BeforeToolCallResult ?? undefined : undefined,
    afterToolCall: enabled.has('afterToolCall') ? async (ctx, signal) => {
      const outcome = await hook('afterToolCall', { context: context(ctx.context),
        call: toolCall(ctx.toolCall.name, ctx.toolCall.id, ctx.args),
        outcome: { result: structuredClone(ctx.result), isError: ctx.isError } }, signal);
      return outcome ? { ...outcome.result, isError: outcome.isError } : undefined;
    } : undefined,
    finishTurn: enabled.has('shouldStopAfterTurn') ? async (ctx, signal) => {
      if (ctx.message.stopReason === 'error' || ctx.message.stopReason === 'aborted') return undefined;
      const stop = await hook('shouldStopAfterTurn', { context: context(ctx.context), message: structuredClone(ctx.message),
        toolResults: structuredClone(ctx.toolResults) }, signal);
      return stop ? { action: 'end' } : undefined;
    } : undefined,
    prepareNextTurnWithContext: enabled.has('prepareNextTurn') ? async (ctx, signal) => {
      const next: { systemPrompt?: string; messages?: AgentMessage[]; model?: AiModel; thinkingLevel?: ThinkingLevel } | null =
        await hook('prepareNextTurn', { context: context(ctx.context), message: structuredClone(ctx.message),
          toolResults: structuredClone(ctx.toolResults) }, signal);
      if (!next) return undefined;
      if (next.model && (new URL(next.model.baseUrl).origin !== url.origin || next.model.api !== config.model.api
          || next.model.provider !== config.model.provider || new URL(next.model.baseUrl).username || new URL(next.model.baseUrl).password)) {
        active!.failure = 'Next-turn model must keep the configured provider origin and API';
        turnSession.abort();
        throw new Error(active!.failure);
      }
      return {
        context: { ...ctx.context,
          messages: withSystem(next.messages ?? ctx.context.messages, next.systemPrompt ?? getCurrentSystemPrompt(ctx.context.messages)) },
        model: next.model, thinkingLevel: next.thinkingLevel,
      };
    } : undefined,
    initialState: {
      systemPrompt: config.systemPrompt, model: config.model,
      tools, messages: history.map(entry => entry.message),
      ...(config.model.thinkingLevel ? { thinkingLevel: config.model.thinkingLevel } : {}),
    },
    streamFn: timed(host.stream ?? createRuntimeStreamFn(config.apiKey, host.fetch)),
  }, async () => { if (active) await host.onEvent({ ...active.identity, type: 'retry' }); });
  const { agent } = turnSession;
  let segments = new SegmentBuffer();
  let segmentCount = 0;
  let drafts = new Map<number, { json: string; at: number }>();
  const parameters = new Map(config.tools.map(tool => [tool.name, tool.parameters as JsonSchema]));

  async function emitSegments(identity: RunIdentity, texts: string[]) {
    for (const text of texts) await host.onEvent({ ...identity, type: 'segment', messageId: currentMessageId, index: segmentCount++, text });
  }

  async function emitDraft(identity: RunIdentity, index: number, block: AssistantMessage['content'][number] | undefined, started: boolean) {
    if (block?.type !== 'toolCall') return;
    const draft = { ...identity, type: 'tool_draft' as const, messageId: assistantMessageId, index,
      ...(block.id ? { toolCallId: block.id } : {}), name: block.name };
    if (started) return host.onEvent({ ...draft, arguments: null });
    const schema = parameters.get(block.name);
    const args = schema ? draftArguments(schema, block.arguments) : null;
    if (args === null) return;
    const json = JSON.stringify(args);
    const last = drafts.get(index);
    const now = Date.now();
    if (last && (last.json === json || now - last.at < 100)) return;
    drafts.set(index, { json, at: now });
    await host.onEvent({ ...draft, arguments: args });
  }

  agent.subscribe(async event => {
    if (!active || active.failure) return;
    if ((event.type === 'message_start' || event.type === 'message_end') && event.message.role === 'system') return;
    const identity = active.identity;
    try {
      if (event.type === 'message_start') {
        currentMessageId = event.message.role === 'user' && inputId
          ? inputId : `${identity.runId}:${++active.counter}`;
        if (ids.has(currentMessageId)) throw new Error('Duplicate message ID');
        ids.add(currentMessageId);
        if (event.message.role === 'assistant') {
          assistantMessageId = currentMessageId;
          segments = new SegmentBuffer();
          segmentCount = 0;
          drafts = new Map();
        }
        if (!active.aborted) await host.onEvent({ ...identity, type: 'message_start', entry: {
          id: currentMessageId, message: structuredClone(event.message),
        } });
      } else if (event.type === 'message_end') {
        if (!active.aborted && event.message.role === 'assistant') await emitSegments(identity, segments.flush());
        const entry = { id: currentMessageId, message: structuredClone(event.message) };
        // pi awaits subscribers before executing tools or requesting the next model response.
        await host.checkpoint(identity, structuredClone(entry));
        history.push(entry);
        if (!active.aborted) await host.onEvent({ ...identity, type: 'message_end', entry: structuredClone(entry) });
      } else if (!active.aborted && event.type === 'message_update') {
        const delta = event.assistantMessageEvent;
        if (delta.type === 'text_start') segments.breakBlock();
        else if (delta.type === 'text_delta') await emitSegments(identity, segments.push(delta.delta));
        else if (delta.type === 'text_end') await emitSegments(identity, segments.flush());
        else if (delta.type === 'toolcall_start' || delta.type === 'toolcall_delta') {
          await emitDraft(identity, delta.contentIndex, delta.partial.content[delta.contentIndex], delta.type === 'toolcall_start');
        }
      } else if (!active.aborted && event.type === 'tool_execution_start') {
        await host.onEvent({ ...identity, type: 'tool_start', messageId: assistantMessageId,
          toolCallId: event.toolCallId, name: event.toolName, arguments: structuredClone(event.args) });
      } else if (!active.aborted && event.type === 'tool_execution_end') {
        await host.onEvent({ ...identity, type: 'tool_end', messageId: assistantMessageId,
          toolCallId: event.toolCallId, result: structuredClone(event.result), isError: event.isError });
      }
    } catch (error) {
      active.failure = error instanceof Error ? error.message : String(error);
      turnSession.abort();
      throw error;
    }
  });

  async function run(runId: string, input?: { id: string; message: UserMessage }): Promise<RunResult> {
    if (closed) throw new Error('Runtime closed');
    if (active) throw new Error('Conversation already running');
    if (!runId || (input && (!input.id || ids.has(input.id)))) throw new Error('Invalid run or input ID');
    // Each run is rehydrated from durable messages, including after a failed checkpoint.
    agent.state.messages = withSystem(structuredClone(history.map(entry => entry.message)), config.systemPrompt);
    const prior = history.map(entry => entry.id.startsWith(`${runId}:`) ? Number(entry.id.slice(runId.length + 1)) : 0)
      .filter(value => Number.isSafeInteger(value) && value >= 0);
    active = { identity: { conversationId: config.conversationId, runId }, aborted: false, counter: Math.max(config.messageOffset ?? 0, ...prior) };
    inputId = input?.id;
    let result: RunResult;
    try {
      await turnSession.runTurn(input ? structuredClone(input.message) : undefined, config.timeoutMs);
      const last = agent.state.messages.at(-1);
      const failure = active.failure ?? agent.state.errorMessage;
      result = active.boundary ? { status: 'requires_execution_location', boundary: active.boundary }
        : active.failure ? { status: 'failed', error: active.failure }
        : active.aborted || (last?.role === 'assistant' && last.stopReason === 'aborted') ? { status: 'aborted' }
        : failure || (last?.role === 'assistant' && last.stopReason === 'error')
          ? { status: 'failed', error: failure ?? 'Model request failed' } : { status: 'complete' };
    } catch (error) {
      result = active.boundary ? { status: 'requires_execution_location', boundary: active.boundary }
        : active.failure ? { status: 'failed', error: active.failure }
        : active.aborted ? { status: 'aborted' }
        : { status: 'failed', error: error instanceof Error ? error.message : String(error) };
    }
    try {
      await host.onEvent({ ...active.identity, type: 'settled', result });
      return result;
    } finally {
      active = undefined;
      inputId = undefined;
    }
  }

  return {
    run,
    abort(runId: string) {
      if (!active || active.identity.runId !== runId) return;
      active.aborted = true;
      turnSession.abort();
    },
    dispose() {
      closed = true;
      if (active) active.aborted = true;
      turnSession.abort();
    },
    get busy() { return active !== undefined; },
    get messages(): StoredMessage[] { return structuredClone(history); },
  };
}
