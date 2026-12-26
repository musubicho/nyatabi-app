import type { StreamFn } from '@earendil-works/pi-agent-core';
import type { AssistantMessage, AssistantMessageEvent, Model, ToolResultMessage, Usage } from '@earendil-works/pi-ai';
import { streamSimple as anthropic } from '@earendil-works/pi-ai/api/anthropic-messages';
import { createAssistantMessageEventStream } from '@earendil-works/pi-ai/utils/event-stream';
import { getCurrentTools } from '@earendil-works/pi-ai/utils/transcript';
import { webFetchInstructions, webSearchInstructions } from '../tools/webSearch.ts';

export interface ServerToolUsage { input: number; cacheRead: number; output: number }

/** Tools the relay runs itself next to the model call; the phone never sees their calls or results. */
export interface ServerTools {
  search(query: string, signal?: AbortSignal): Promise<{ text: string; usage: ServerToolUsage }>;
  /** `usage` is set when the page was read through a model, such as a browser fetch the gateway summarizes. */
  fetch(url: string, signal?: AbortSignal): Promise<{ text: string; usage?: ServerToolUsage }>;
}

// After this many rounds that ran server tools, the model gets one more round without them and has to answer.
const TOOL_ROUNDS = 4;
const NOT_RUN = 'Not run: a server tool ran in the same step. Call this tool again if it is still needed after reading those results.';

const DEFINITIONS = [
  {
    name: 'web_search',
    description: `Search the web; returns sources with titles, URLs and key facts. ${webSearchInstructions}`,
    input_schema: { type: 'object', properties: { query: { type: 'string', description: 'What to look up, phrased as a search query.' } }, required: ['query'] },
  },
  {
    name: 'web_fetch',
    description: `Read a web page as plain text. ${webFetchInstructions}`,
    input_schema: { type: 'object', properties: { url: { type: 'string', description: 'The http or https URL to read.' } }, required: ['url'] },
  },
];
const NAMES = new Set(DEFINITIONS.map(definition => definition.name));

type Options = Parameters<StreamFn>[2] & { apiKey: string; fetch: typeof globalThis.fetch };
type RequestUsage = { input: number; cacheRead: number; cacheWrite: number };

// Not a type guard: a false result must leave client tool calls in the union.
const isServerCall = (block: AssistantMessage['content'][number]): boolean => block.type === 'toolCall' && NAMES.has(block.name);

function add(total: Usage, usage: Partial<Usage>): Usage {
  const input = total.input + (usage.input ?? 0);
  const output = total.output + (usage.output ?? 0);
  const cacheRead = total.cacheRead + (usage.cacheRead ?? 0);
  const cacheWrite = total.cacheWrite + (usage.cacheWrite ?? 0);
  return { ...total, input, output, cacheRead, cacheWrite, totalTokens: input + output + cacheRead + cacheWrite,
    cost: { ...total.cost, total: total.cost.total + (usage.cost?.total ?? 0) } };
}

/**
 * Offers web_search and web_fetch as function tools and runs them here. Rounds that called them stay inside this call: the caller
 * sees one assistant message holding the text of every round and the client tool calls of the last one.
 */
export function streamWithServerTools(model: Model<'anthropic-messages'>, context: Parameters<StreamFn>[1], options: Options, tools: ServerTools) {
  const out = createAssistantMessageEventStream();
  const hasTools = getCurrentTools(context.messages).length > 0;
  const kept: AssistantMessage['content'] = [];
  let usage: Usage | undefined;
  let request: RequestUsage | undefined;
  let searches = 0;
  void (async () => {
    let started = false;
    let messages = context.messages;
    for (let round = 0; ; round++) {
      const offer = hasTools && round < TOOL_ROUNDS;
      const before = usage;
      const merge = (partial: AssistantMessage): AssistantMessage =>
        ({ ...partial, content: [...kept, ...partial.content.filter(block => !isServerCall(block))], usage: before ? add(before, partial.usage) : partial.usage });
      // Client tool calls wait for the end of the round: a round that ran server tools drops them, and the phone must never see them.
      const held: AssistantMessageEvent[] = [];
      const stream = anthropic(model, { ...context, messages } as typeof context, { ...options, onPayload: async (params, payloadModel) => {
        const next = (await options.onPayload?.(params, payloadModel) ?? params) as { tools?: unknown[] };
        if (offer) return { ...next, tools: [...(next.tools ?? []), ...DEFINITIONS] };
        // Reasoning models think unless told not to and bill it against max_tokens, which can use up a small compaction or memory budget.
        return hasTools ? next : { ...next, thinking: { type: 'disabled' } };
      } });
      let final: Extract<AssistantMessageEvent, { type: 'done' | 'error' }> | undefined;
      for await (const event of stream) {
        if (event.type === 'done' || event.type === 'error') { final = event; break; }
        if (event.type === 'start') {
          if (!started) out.push({ type: 'start', partial: merge(event.partial) });
          started = true;
          continue;
        }
        const block = event.partial.content[event.contentIndex];
        if (block && isServerCall(block)) continue;
        const contentIndex = kept.length + event.partial.content.slice(0, event.contentIndex).filter(entry => !isServerCall(entry)).length;
        const forwarded = { ...event, contentIndex, partial: merge(event.partial) } as AssistantMessageEvent;
        if (block?.type === 'toolCall') held.push(forwarded);
        else out.push(forwarded);
      }
      if (!final) throw new Error('Model stream ended without a terminal event');
      const message = final.type === 'done' ? final.message : final.error;
      request ??= { input: message.usage.input, cacheRead: message.usage.cacheRead, cacheWrite: message.usage.cacheWrite };
      if (final.type === 'error' || !offer || !message.content.some(isServerCall)) {
        held.forEach(event => out.push(event));
        const merged = merge(message);
        Object.assign(merged.usage, { request, searches });
        if (final.type === 'error') out.push({ type: 'error', reason: final.reason, error: merged });
        else {
          const reason = final.reason === 'toolUse' && !merged.content.some(block => block.type === 'toolCall') ? 'stop' : final.reason;
          out.push({ type: 'done', reason, message: { ...merged, stopReason: reason } });
        }
        return;
      }
      kept.push(...message.content.filter(block => block.type !== 'toolCall'));
      usage = before ? add(before, message.usage) : message.usage;
      const results: ToolResultMessage[] = [];
      for (const call of message.content.filter(block => block.type === 'toolCall')) {
        let text = NOT_RUN;
        let isError = true;
        if (isServerCall(call)) {
          try {
            if (call.name === 'web_search') {
              const found = await tools.search(String(call.arguments.query ?? ''), options.signal);
              usage = add(usage, found.usage);
              searches++;
              ({ text } = found);
            } else {
              const read = await tools.fetch(String(call.arguments.url ?? ''), options.signal);
              if (read.usage) usage = add(usage, read.usage);
              ({ text } = read);
            }
            isError = false;
          } catch (error) {
            if (options.signal?.aborted) throw error;
            text = `${call.name} failed (${error instanceof Error ? error.message : String(error)}); answer without it and say the information could not be checked.`;
          }
        }
        results.push({ role: 'toolResult', toolCallId: call.id, toolName: call.name, content: [{ type: 'text', text }], isError, timestamp: Date.now() });
      }
      messages = [...messages, message, ...results] as typeof messages;
    }
  })().catch(error => {
    const aborted = options.signal?.aborted ?? false;
    const spent = usage ?? { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } };
    out.push({ type: 'error', reason: aborted ? 'aborted' : 'error', error: {
      role: 'assistant', content: [...kept], api: model.api, provider: model.provider, model: model.id, timestamp: Date.now(),
      stopReason: aborted ? 'aborted' : 'error', errorMessage: error instanceof Error ? error.message : String(error),
      usage: { ...spent, request, searches } as Usage,
    } });
  });
  return out;
}
