import type { StreamFn } from '@earendil-works/pi-agent-core';
import type { AssistantMessage, AssistantMessageEvent } from '@earendil-works/pi-ai';
import { createAssistantMessageEventStream } from '@earendil-works/pi-ai/utils/event-stream';
import { parseStreamingJson } from '@earendil-works/pi-ai/utils/json-parse';

export interface RelayTransport {
  url: string;
  token: string;
  runId: string;
  conversationId: string;
  turnId: string;
  timeZone: string;
  headers?: Record<string, string>;
  /** A group run: when the asker's own points run out, members of this group who share theirs may pay. */
  poolLedgerId?: string;
}

type WireEvent = Record<string, any>;

/** Partial messages grow with every token. Send each delta once instead of an O(n²) stream. */
export function relayEvent(event: AssistantMessageEvent): WireEvent {
  const { partial, ...wire } = event as any;
  return partial && event.type.endsWith('_start')
    ? { ...wire, block: structuredClone(partial.content[wire.contentIndex]) }
    : event.type === 'start' ? { ...wire, partial: structuredClone(partial) } : wire;
}

export function relaySnapshot(message: AssistantMessage, complete: boolean): WireEvent[] {
  const partial = { ...message, content: [] };
  const result: WireEvent[] = [{ type: 'start', partial }];
  message.content.forEach((block, contentIndex) => {
    if (block.type === 'text') {
      result.push({ type: 'text_start', contentIndex, block: { ...block, text: '' } },
        { type: 'text_delta', contentIndex, delta: block.text }, { type: 'text_end', contentIndex, content: block.text });
    } else if (block.type === 'thinking') {
      result.push({ type: 'thinking_start', contentIndex, block: { ...block, thinking: '' } },
        { type: 'thinking_delta', contentIndex, delta: block.thinking }, { type: 'thinking_end', contentIndex, content: block.thinking });
    } else {
      result.push({ type: 'toolcall_start', contentIndex, block: { ...block, arguments: {} } },
        { type: 'toolcall_delta', contentIndex, delta: JSON.stringify(block.arguments) }, { type: 'toolcall_end', contentIndex, toolCall: block });
    }
  });
  if (complete) result.push(message.stopReason === 'error' || message.stopReason === 'aborted'
    ? { type: 'error', reason: message.stopReason, error: message }
    : { type: 'done', reason: message.stopReason, message });
  return result;
}

export type RelayKind = 'turn' | 'compaction' | 'memory' | 'ledgerForm' | 'planForm' | 'receipt' | 'expenseForm';

export function createRelayStream(transport: RelayTransport, fetch: typeof globalThis.fetch, kind: RelayKind): StreamFn {
  return (model, context, options) => {
    const stream = createAssistantMessageEventStream();
    let partial: AssistantMessage = {
      role: 'assistant', api: model.api, provider: model.provider, model: model.id, content: [], timestamp: Date.now(), stopReason: 'stop',
      usage: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } },
    };
    let finished = false;
    const argumentsText = new Map<number, string>();
    const push = (wire: WireEvent) => {
      if (wire.type === 'start') partial = wire.partial;
      else if (wire.type.endsWith('_start')) partial.content[wire.contentIndex] = wire.block;
      else if (wire.type === 'text_delta') (partial.content[wire.contentIndex] as any).text += wire.delta;
      else if (wire.type === 'thinking_delta') (partial.content[wire.contentIndex] as any).thinking += wire.delta;
      else if (wire.type === 'toolcall_delta') {
        const text = (argumentsText.get(wire.contentIndex) ?? '') + wire.delta;
        argumentsText.set(wire.contentIndex, text);
        (partial.content[wire.contentIndex] as any).arguments = parseStreamingJson(text);
      } else if (wire.type === 'toolcall_end') partial.content[wire.contentIndex] = wire.toolCall;
      if (wire.type === 'done' || wire.type === 'error') finished = true;
      const { block: _, ...event } = wire;
      stream.push((wire.type === 'done' || wire.type === 'error' ? event : { ...event, partial: structuredClone(partial) }) as AssistantMessageEvent);
    };
    void (async () => {
      try {
        const headers = new Headers(transport.headers);
        headers.set('content-type', 'application/json');
        headers.set('authorization', `Bearer ${transport.token}`);
        const response = await fetch(transport.url, {
          method: 'POST', signal: options?.signal,
          headers,
          body: JSON.stringify({ runId: transport.runId, conversationId: transport.conversationId, turnId: transport.turnId, timeZone: transport.timeZone,
            ...(transport.poolLedgerId ? { poolLedgerId: transport.poolLedgerId } : {}), expectedModel: { id: model.id, api: model.api, provider: model.provider, baseUrl: model.baseUrl }, kind, context,
            maxTokens: options?.maxTokens ?? model.maxTokens, temperature: options?.temperature, reasoning: options?.reasoning }),
        });
        if (!response.ok || !response.body) {
          const error = await response.text();
          throw new Error(`${response.status} ${error.slice(0, 300)}`);
        }
        const reader = response.body.getReader();
        const abort = () => { void reader.cancel().catch(() => {}); };
        options?.signal?.addEventListener('abort', abort, { once: true });
        if (options?.signal?.aborted) abort();
        const decoder = new TextDecoder();
        let buffer = '';
        try {
          while (!finished) {
            const chunk = await reader.read();
            if (chunk.done) break;
            buffer += decoder.decode(chunk.value, { stream: true });
            let at: number;
            while ((at = buffer.indexOf('\n')) >= 0) {
              const line = buffer.slice(0, at); buffer = buffer.slice(at + 1);
              if (line.startsWith('data: ')) push(JSON.parse(line.slice(6)));
            }
          }
          if (!finished) throw new Error('Model relay stream interrupted');
        } finally {
          options?.signal?.removeEventListener('abort', abort);
          // A cancel after done races the native end and records a finished reply as cancelled.
          if (!finished) await reader.cancel().catch(() => {});
        }
      } catch (error) {
        if (!finished) {
          const reason = options?.signal?.aborted ? 'aborted' : 'error';
          stream.push({ type: 'error', reason, error: { ...partial, stopReason: reason, errorMessage: error instanceof Error ? error.message : String(error) } });
        }
      } finally { stream.end(); }
    })();
    return stream;
  };
}
