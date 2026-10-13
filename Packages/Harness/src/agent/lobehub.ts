import type { AssistantMessage, AssistantMessageEventStream, Model, SimpleStreamOptions, ToolCall, TranscriptContext } from '@earendil-works/pi-ai';
import { createAssistantMessageEventStream } from '@earendil-works/pi-ai/utils/event-stream';
import { getCurrentSystemPrompt, getCurrentTools } from '@earendil-works/pi-ai/utils/transcript';

export const LOBEHUB_API = 'lobehub-webapi';

type Json = Record<string, any>;
type LobeHubOptions = SimpleStreamOptions & { fetch: typeof globalThis.fetch };

const object = (value: unknown): Json | null => (value && typeof value === 'object' && !Array.isArray(value) ? (value as Json) : null);
const text = (value: unknown): string | null => (typeof value === 'string' ? value : null);
const number = (value: unknown, fallback = 0) => (typeof value === 'number' && Number.isFinite(value) ? value : fallback);

export function httpError(status: number, body: string): Error {
  if (status === 401 || status === 403) return new Error('lobehubAuth');
  if (status === 402) return new Error('lobehubQuota');
  if (status === 404) return new Error('lobehubModel');
  if (status === 429) return new Error('lobehubRateLimit');
  return new Error(status >= 500 ? 'lobehubUnavailable' : 'lobehubFailed', { cause: `${status} ${body}` });
}

function parseEvents(buffer: string): { events: { event: string | null; data: string }[]; rest: string } {
  const blocks = buffer.replaceAll('\r\n', '\n').split('\n\n');
  const rest = blocks.pop() ?? '';
  return {
    rest,
    events: blocks.flatMap((block) => {
      const lines = block.split('\n');
      const event = lines.find((line) => line.startsWith('event:'))?.slice(6).trim() ?? null;
      const data = lines.filter((line) => line.startsWith('data:')).map((line) => line.slice(5).trimStart()).join('\n');
      return data ? [{ event, data }] : [];
    }),
  };
}

function lobehubMessages(context: TranscriptContext): Json[] {
  const systemPrompt = getCurrentSystemPrompt(context.messages);
  const messages: Json[] = systemPrompt ? [{ role: 'system', content: systemPrompt }] : [];
  for (const message of context.messages) {
    if (message.role === 'system') continue;
    if (message.role === 'user') {
      const content = typeof message.content === 'string'
        ? message.content
        : message.content.map((part) => part.type === 'text'
          ? { type: 'text', text: part.text }
          : { type: 'image_url', image_url: { url: `data:${part.mimeType};base64,${part.data}` } });
      messages.push({ role: 'user', content });
    } else if (message.role === 'toolResult') {
      messages.push({
        role: 'tool', tool_call_id: message.toolCallId,
        content: message.content.map((part) => (part.type === 'text' ? part.text : `[image:${part.mimeType}]`)).join('\n'),
      });
    } else {
      const calls = message.content.filter((part): part is ToolCall => part.type === 'toolCall');
      messages.push({
        role: 'assistant',
        content: message.content.filter((part) => part.type === 'text').map((part) => part.text).join(''),
        ...(calls.length ? {
          tool_calls: calls.map((call) => ({ id: call.id, type: 'function', function: { name: call.name, arguments: JSON.stringify(call.arguments) } })),
        } : {}),
      });
    }
  }
  return messages;
}

export function usageOf(raw: Json): AssistantMessage['usage'] {
  return {
    input: number(raw.inputCacheMissTokens),
    output: number(raw.totalOutputTokens),
    cacheRead: number(raw.inputCachedTokens),
    cacheWrite: number(raw.inputWriteCacheTokens),
    totalTokens: number(raw.totalTokens),
    cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: number(raw.cost) },
  };
}

async function run(stream: AssistantMessageEventStream, output: AssistantMessage, model: Model<any>, context: TranscriptContext, options: LobeHubOptions) {
  const tools = getCurrentTools(context.messages);
  let activeText: number | null = null;
  let activeThinking: number | null = null;
  const calls: { id: string; name: string; args: string }[] = [];
  const slots = new Map<number, number>();
  let stop: string | null = null;
  let speed: { ttftMs: number; durationMs: number } | null = null;
  try {
    stream.push({ type: 'start', partial: structuredClone(output) });
    const response = await options.fetch(`${model.baseUrl}/webapi/chat/lobehub`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'Oidc-Auth': options.apiKey ?? '' },
      body: JSON.stringify({
        model: model.id,
        messages: lobehubMessages(context),
        stream: true,
        ...(tools.length ? { tools: tools.map((tool) => ({ type: 'function', function: tool })) } : {}),
        ...(options.maxTokens === undefined ? {} : { max_tokens: options.maxTokens }),
      }),
      signal: options.signal,
    });
    if (!response.ok) throw httpError(response.status, (await response.text()).slice(0, 500));
    if (!response.body) throw new Error('lobehubFailed');
    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let buffer = '';
    for (;;) {
      const { done, value } = await reader.read();
      buffer += decoder.decode(value, { stream: !done });
      const parsed = parseEvents(buffer);
      buffer = parsed.rest;
      for (const raw of parsed.events) {
        if (raw.data === '[DONE]') continue;
        const decoded = JSON.parse(raw.data) as unknown;
        const event = object(decoded) ?? {};
        const type = raw.event ?? text(event.type);
        const delta = text(decoded) ?? text(event.text) ?? text(event.content) ?? text(event.delta) ?? '';
        if ((type === 'text' || type === 'content_part') && delta) {
          if (activeText === null) {
            activeText = output.content.length;
            output.content.push({ type: 'text', text: '' });
            stream.push({ type: 'text_start', contentIndex: activeText, partial: structuredClone(output) });
          }
          const block = output.content[activeText];
          if (block?.type === 'text') block.text += delta;
          stream.push({ type: 'text_delta', contentIndex: activeText, delta, partial: structuredClone(output) });
        } else if ((type === 'reasoning' || type === 'reasoning_part') && delta) {
          if (activeThinking === null) {
            activeThinking = output.content.length;
            output.content.push({ type: 'thinking', thinking: '' });
            stream.push({ type: 'thinking_start', contentIndex: activeThinking, partial: structuredClone(output) });
          }
          const block = output.content[activeThinking];
          if (block?.type === 'thinking') block.thinking += delta;
          stream.push({ type: 'thinking_delta', contentIndex: activeThinking, delta, partial: structuredClone(output) });
        } else if (type === 'usage') {
          output.usage = usageOf(object(event.usage) ?? object(event.data) ?? event);
        } else if (type === 'speed') {
          // LobeHub's `duration` is generation time only; `latency` spans request to stream end.
          const data = object(event.data) ?? event;
          if (typeof data.ttft === 'number') speed = { ttftMs: Math.round(data.ttft), durationMs: Math.round(number(data.latency, data.ttft + number(data.duration))) };
        } else if (type === 'tool_calls') {
          const list = Array.isArray(decoded) ? decoded : Array.isArray(event.tool_calls) ? event.tool_calls : [];
          for (const [position, rawCall] of list.entries()) {
            const call = object(rawCall);
            const fn = object(call?.function);
            const index = number(call?.index, position);
            const id = text(call?.id);
            const slot = slots.get(index);
            const existing = slot === undefined ? undefined : calls[slot];
            if (!existing || (id && id !== existing.id)) {
              slots.set(index, calls.length);
              calls.push({ id: id ?? `tool-${calls.length}`, name: text(fn?.name) ?? 'unknown_tool', args: text(fn?.arguments) ?? '' });
            } else {
              existing.name = text(fn?.name) ?? existing.name;
              existing.args += text(fn?.arguments) ?? '';
            }
          }
        } else if (type === 'stop') {
          stop = text(decoded) ?? text(event.reason);
        } else if (type === 'error') {
          throw new Error(text(decoded) ?? text(event.message) ?? text(event.error) ?? 'lobehubFailed');
        }
      }
      if (done) break;
    }
    for (const index of [activeThinking, activeText]) {
      const block = index === null ? undefined : output.content[index];
      if (block?.type === 'text') stream.push({ type: 'text_end', contentIndex: index!, content: block.text, partial: structuredClone(output) });
      if (block?.type === 'thinking') stream.push({ type: 'thinking_end', contentIndex: index!, content: block.thinking, partial: structuredClone(output) });
    }
    for (const call of calls) {
      let args: Record<string, any>;
      try {
        args = call.args ? JSON.parse(call.args) : {};
      } catch {
        args = { _raw: call.args };
      }
      const toolCall: ToolCall = { type: 'toolCall', id: call.id, name: call.name, arguments: args };
      const contentIndex = output.content.length;
      output.content.push(toolCall);
      stream.push({ type: 'toolcall_start', contentIndex, partial: structuredClone(output) });
      stream.push({ type: 'toolcall_delta', contentIndex, delta: call.args, partial: structuredClone(output) });
      stream.push({ type: 'toolcall_end', contentIndex, toolCall, partial: structuredClone(output) });
    }
    if (speed) Object.assign(output.usage, speed);
    output.stopReason = calls.length ? 'toolUse' : stop === 'length' ? 'length' : 'stop';
    stream.push({ type: 'done', reason: output.stopReason, message: output });
    stream.end(output);
  } catch (error) {
    output.stopReason = options.signal?.aborted ? 'aborted' : 'error';
    output.errorMessage = error instanceof Error ? error.message : String(error);
    stream.push({ type: 'error', reason: output.stopReason, error: output });
    stream.end(output);
  }
}

export function streamLobeHub(model: Model<any>, context: TranscriptContext, options: LobeHubOptions): AssistantMessageEventStream {
  const output: AssistantMessage = {
    role: 'assistant', content: [], api: LOBEHUB_API, provider: model.provider, model: model.id,
    usage: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } },
    stopReason: 'stop', timestamp: Date.now(),
  };
  const stream = createAssistantMessageEventStream();
  void Promise.resolve().then(() => run(stream, output, model, context, options));
  return stream;
}
