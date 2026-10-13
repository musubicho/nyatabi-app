import type { StreamFn } from '@earendil-works/pi-agent-core';
import type { Model, ModelThinkingLevel } from '@earendil-works/pi-ai';
import { streamSimple as anthropic } from '@earendil-works/pi-ai/api/anthropic-messages';
import { streamSimple as completions } from '@earendil-works/pi-ai/api/openai-completions';
import { getCurrentTools } from '@earendil-works/pi-ai/utils/transcript';
import { LOBEHUB_API, streamLobeHub } from './lobehub.ts';

const DEEPSEEK_WEB_SEARCH = { type: 'web_search_20250305', name: 'web_search' };

interface DeepSeekUsage {
  request?: { input: number; cacheRead: number; cacheWrite: number };
  searches: number;
}

// DeepSeek folds web search results into the final usage; message_start still reports the request as we sent it.
function scanUsage(fetch: typeof globalThis.fetch, found: DeepSeekUsage): typeof globalThis.fetch {
  return async (input, init) => {
    const response = await fetch(input, init);
    if (!response.body || typeof TransformStream === 'undefined') return response;
    const decoder = new TextDecoder();
    let buffered = '';
    const read = (line: string) => {
      if (!line.startsWith('data: ')) return;
      const event = JSON.parse(line.slice(6)) as { type: string; message?: { usage?: Record<string, number> }; usage?: { server_tool_use?: { web_search_requests?: number } } };
      const usage = event.message?.usage;
      if (event.type === 'message_start' && usage) {
        found.request = { input: usage.input_tokens ?? 0, cacheRead: usage.cache_read_input_tokens ?? 0, cacheWrite: usage.cache_creation_input_tokens ?? 0 };
      }
      if (event.type === 'message_delta') found.searches = event.usage?.server_tool_use?.web_search_requests ?? 0;
    };
    const body = response.body.pipeThrough(new TransformStream<Uint8Array, Uint8Array>({
      transform(chunk, controller) {
        buffered += decoder.decode(chunk, { stream: true });
        const lines = buffered.split('\n');
        buffered = lines.pop()!;
        lines.forEach(read);
        controller.enqueue(chunk);
      },
    }));
    return new Response(body, { status: response.status, statusText: response.statusText, headers: response.headers });
  };
}

export function hasWebSearch(model: { api: string; baseUrl: string }): boolean {
  return model.api === 'anthropic-messages' && /^https?:\/\/([^/:?#]+)/i.exec(model.baseUrl)?.[1].toLowerCase() === 'api.deepseek.com';
}

export type AiModel = (Model<'anthropic-messages'> | Model<'openai-completions'> | Model<typeof LOBEHUB_API>) & {
  thinkingLevel?: ModelThinkingLevel;
};

/** Kansoku's runtimeStreamFn boundary, scoped to one iOS conversation's credentials. */
export function createRuntimeStreamFn(apiKey: string, fetch: typeof globalThis.fetch): StreamFn {
  return (model, context, options) => {
    // The session owns retries; the provider must not add another retry loop.
    const request = { ...options, apiKey, fetch, maxRetries: 0 };
    if (model.api === 'anthropic-messages') {
      if (!hasWebSearch(model)) return anthropic(model as Model<'anthropic-messages'>, context, request);
      const hasTools = getCurrentTools(context.messages).length > 0;
      const found: DeepSeekUsage = { searches: 0 };
      const stream = anthropic(model as Model<'anthropic-messages'>, context, { ...request, fetch: scanUsage(fetch, found), onPayload: async (params, payloadModel) => {
        const next = (await options?.onPayload?.(params, payloadModel) ?? params) as { tools?: unknown[] };
        // DeepSeek runs web search server-side; pi drops its server_tool_use/web_search_tool_result blocks, so only the answer text stays in history.
        if (hasTools) return { ...next, tools: [...(next.tools ?? []), DEEPSEEK_WEB_SEARCH] };
        // DeepSeek thinks unless told not to and bills thinking against max_tokens, which can use up a small compaction or memory budget before any text.
        return { ...next, thinking: { type: 'disabled' } };
      } });
      const push = stream.push.bind(stream);
      stream.push = event => {
        if (event.type === 'done') Object.assign(event.message.usage, { request: found.request, searches: found.searches });
        push(event);
      };
      return stream;
    }
    if (model.api === LOBEHUB_API) return streamLobeHub(model, context, request);
    if (model.api !== 'openai-completions') throw new Error('Unsupported model API');
    let requestModel = model as Model<'openai-completions'>;
    if (options?.sessionId && new URL(model.baseUrl).hostname.toLowerCase() === 'openrouter.ai') {
      requestModel = { ...requestModel, compat: {
        ...requestModel.compat, sendSessionAffinityHeaders: true, sessionAffinityFormat: 'openrouter',
      } };
    }
    return completions(requestModel, context, request);
  };
}
