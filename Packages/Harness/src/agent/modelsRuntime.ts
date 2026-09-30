import type { StreamFn } from '@earendil-works/pi-agent-core';
import type { Model, ModelThinkingLevel } from '@earendil-works/pi-ai';
import { streamSimple as anthropic } from '@earendil-works/pi-ai/api/anthropic-messages';
import { streamSimple as completions } from '@earendil-works/pi-ai/api/openai-completions';
import { LOBEHUB_API, streamLobeHub } from './lobehub.ts';

const DEEPSEEK_WEB_SEARCH = { type: 'web_search_20250305', name: 'web_search' };

export type AiModel = (Model<'anthropic-messages'> | Model<'openai-completions'> | Model<typeof LOBEHUB_API>) & {
  thinkingLevel?: ModelThinkingLevel;
};

/** Kansoku's runtimeStreamFn boundary, scoped to one iOS conversation's credentials. */
export function createRuntimeStreamFn(apiKey: string, fetch: typeof globalThis.fetch): StreamFn {
  return (model, context, options) => {
    // The session owns retries; the provider must not add another retry loop.
    const request = { ...options, apiKey, fetch, maxRetries: 0 };
    if (model.api === 'anthropic-messages') {
      if (new URL(model.baseUrl).hostname.toLowerCase() !== 'api.deepseek.com') {
        return anthropic(model as Model<'anthropic-messages'>, context, request);
      }
      const hasTools = !!context.tools?.length;
      return anthropic(model as Model<'anthropic-messages'>, context, { ...request, onPayload: async (params, payloadModel) => {
        const next = (await options?.onPayload?.(params, payloadModel) ?? params) as { tools?: unknown[] };
        // DeepSeek runs web search server-side; pi drops its server_tool_use/web_search_tool_result blocks, so only the answer text stays in history.
        if (hasTools) return { ...next, tools: [...(next.tools ?? []), DEEPSEEK_WEB_SEARCH] };
        // DeepSeek thinks unless told not to and bills thinking against max_tokens, which can use up a small compaction or memory budget before any text.
        return { ...next, thinking: { type: 'disabled' } };
      } });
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
