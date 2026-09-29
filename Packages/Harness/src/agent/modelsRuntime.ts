import type { StreamFn } from '@earendil-works/pi-agent-core';
import type { Model, ModelThinkingLevel } from '@earendil-works/pi-ai';
import { streamSimple as anthropic } from '@earendil-works/pi-ai/api/anthropic-messages';
import { streamSimple as completions } from '@earendil-works/pi-ai/api/openai-completions';
import { LOBEHUB_API, streamLobeHub } from './lobehub.ts';

export type AiModel = (Model<'anthropic-messages'> | Model<'openai-completions'> | Model<typeof LOBEHUB_API>) & {
  thinkingLevel?: ModelThinkingLevel;
};

/** Kansoku's runtimeStreamFn boundary, scoped to one iOS conversation's credentials. */
export function createRuntimeStreamFn(apiKey: string, fetch: typeof globalThis.fetch): StreamFn {
  return (model, context, options) => {
    // The session owns retries; the provider must not add another retry loop.
    const request = { ...options, apiKey, fetch, maxRetries: 0 };
    if (model.api === 'anthropic-messages') return anthropic(model as Model<'anthropic-messages'>, context, request);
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
