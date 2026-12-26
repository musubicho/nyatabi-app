import assert from 'node:assert/strict';
import test from 'node:test';
import type { AssistantMessage, AssistantMessageEvent, Model } from '@earendil-works/pi-ai';
import { normalizeContext } from '@earendil-works/pi-ai/utils/transcript';
import { createRuntimeStreamFn, hasWebSearch } from '../src/agent/modelsRuntime.ts';
import type { ServerTools } from '../src/agent/serverTools.ts';

const model = {
  id: 'deepseek/deepseek-v4.1-flash', name: 'deepseek/deepseek-v4.1-flash', api: 'anthropic-messages', provider: 'vercel',
  baseUrl: 'https://ai-gateway.vercel.sh', reasoning: false, input: ['text', 'image'],
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 }, contextWindow: 1_000_000, maxTokens: 32_768,
} as unknown as Model<'anthropic-messages'>;

const tools = [{ name: 'propose_plan', description: 'card', parameters: { type: 'object', properties: {} } as never }];

interface SentBody {
  tools?: { name: string }[];
  thinking?: { type: string };
  messages: { role: string; content: { type: string; tool_use_id?: string; is_error?: boolean; content?: unknown }[] }[];
}
type Extra = { request: { input: number; cacheRead: number; cacheWrite: number }; searches: number };

const sse = (events: object[]) => new Response(events.map(event => `event: ${(event as { type: string }).type}\ndata: ${JSON.stringify(event)}\n\n`).join(''),
  { status: 200, headers: { 'content-type': 'text/event-stream' } });

const text = (index: number, value: string) => [
  { type: 'content_block_start', index, content_block: { type: 'text', text: '' } },
  { type: 'content_block_delta', index, delta: { type: 'text_delta', text: value } },
  { type: 'content_block_stop', index },
];

const toolUse = (index: number, id: string, name: string, input: object) => [
  { type: 'content_block_start', index, content_block: { type: 'tool_use', id, name, input: {} } },
  { type: 'content_block_delta', index, delta: { type: 'input_json_delta', partial_json: JSON.stringify(input) } },
  { type: 'content_block_stop', index },
];

const message = (input: number, output: number, stop: string, blocks: object[]) => [
  { type: 'message_start', message: { id: 'm', model: model.id, usage: { input_tokens: input, cache_read_input_tokens: 100, output_tokens: 0 } } },
  ...blocks,
  { type: 'message_delta', delta: { stop_reason: stop }, usage: { input_tokens: input, cache_read_input_tokens: 100, output_tokens: output } },
  { type: 'message_stop' },
];

function serverTools(calls: string[], failing = false, browsed = false): ServerTools {
  return {
    search: async query => {
      calls.push(`search:${query}`);
      if (failing) throw new Error('down');
      return { text: '- Ramen Festa — https://ra-fes.com — Oct 30–Nov 3', usage: { input: 6000, cacheRead: 1000, output: 300 } };
    },
    fetch: async url => {
      calls.push(`fetch:${url}`);
      return { text: `URL: ${url}\nOpen 11:00–20:00`, ...(browsed ? { usage: { input: 7000, cacheRead: 0, output: 200 } } : {}) };
    },
  };
}

async function run(rounds: object[][], options: { failing?: boolean; browsed?: boolean } = {}) {
  const bodies: SentBody[] = [];
  const calls: string[] = [];
  const fetch = (async (_url: string, init: RequestInit) => {
    bodies.push(JSON.parse(String(init.body)) as SentBody);
    return sse(rounds[bodies.length - 1]!);
  }) as unknown as typeof globalThis.fetch;
  const stream = await createRuntimeStreamFn('key', fetch, serverTools(calls, options.failing, options.browsed))(model,
    normalizeContext({ systemPrompt: 's', messages: [{ role: 'user', content: 'ramen show dates', timestamp: 1 }], tools }), {});
  const events: AssistantMessageEvent[] = [];
  for await (const event of stream) events.push(event);
  const result = await stream.result();
  return { bodies, calls, events, result, extra: result.usage as unknown as Extra };
}

const lastResults = (body: SentBody) => body.messages.at(-1)!.content;
const partials = (events: AssistantMessageEvent[]): AssistantMessage[] => events.flatMap(event => 'partial' in event ? [event.partial] : []);

test('gateway models get web_search and web_fetch listed in the prompt', () => {
  assert.equal(hasWebSearch(model), true);
  assert.equal(hasWebSearch({ api: 'anthropic-messages', baseUrl: 'https://api.example.com/anthropic' }), false);
});

test('runs web_search on the server and returns one reply holding the text of both rounds', async () => {
  const { bodies, calls, events, result, extra } = await run([
    message(500, 20, 'tool_use', [...text(0, 'Let me check. '), ...toolUse(1, 'call_1', 'web_search', { query: 'Tokyo Ramen Show 2026' })]),
    message(900, 40, 'end_turn', text(0, 'It runs Oct 30–Nov 3.')),
  ]);
  assert.deepEqual(bodies[0]!.tools?.map(tool => tool.name), ['propose_plan', 'web_search', 'web_fetch']);
  assert.deepEqual(calls, ['search:Tokyo Ramen Show 2026']);
  const [toolResult] = lastResults(bodies[1]!);
  assert.equal(toolResult!.type, 'tool_result');
  assert.equal(toolResult!.tool_use_id, 'call_1');
  assert.match(JSON.stringify(toolResult!.content), /ra-fes\.com/);

  assert.equal(result.stopReason, 'stop');
  assert.deepEqual(result.content.map(block => block.type === 'text' ? block.text : block.type), ['Let me check. ', 'It runs Oct 30–Nov 3.']);
  assert.ok(partials(events).every(partial => partial.content.every(block => block.type !== 'toolCall')));
  assert.deepEqual(events.flatMap(event => event.type === 'text_start' ? [event.contentIndex] : []), [0, 1]);
  assert.equal(events.filter(event => event.type === 'start').length, 1);
  // Both model rounds plus the search digest are billed; request is what the first round alone used.
  assert.deepEqual([result.usage.input, result.usage.cacheRead, result.usage.output], [500 + 900 + 6000, 100 + 100 + 1000, 20 + 40 + 300]);
  assert.deepEqual(extra.request, { input: 500, cacheRead: 100, cacheWrite: 0 });
  assert.equal(extra.searches, 1);
});

test('runs web_fetch on the server without counting it as a search', async () => {
  const { bodies, calls, extra } = await run([
    message(500, 20, 'tool_use', toolUse(0, 'call_1', 'web_fetch', { url: 'https://ra-fes.com/gaiyo.html' })),
    message(900, 40, 'end_turn', text(0, 'Open 11:00–20:00.')),
  ]);
  assert.deepEqual(calls, ['fetch:https://ra-fes.com/gaiyo.html']);
  assert.match(JSON.stringify(lastResults(bodies[1]!)[0]!.content), /11:00/);
  assert.equal(extra.searches, 0);
});

test('counts the tokens of a page read through the gateway browser', async () => {
  const { result } = await run([
    message(500, 20, 'tool_use', toolUse(0, 'call_1', 'web_fetch', { url: 'https://spa.example/' })),
    message(900, 40, 'end_turn', text(0, 'Open 11:00–20:00.')),
  ], { browsed: true });
  assert.deepEqual([result.usage.input, result.usage.output], [500 + 900 + 7000, 20 + 40 + 200]);
});

test('drops client tool calls from a round that ran server tools and asks the model to call them again', async () => {
  const { bodies, events, result } = await run([
    message(500, 20, 'tool_use', [...toolUse(0, 'call_1', 'web_search', { query: 'q' }), ...toolUse(1, 'call_2', 'propose_plan', {})]),
    message(900, 40, 'tool_use', toolUse(0, 'call_3', 'propose_plan', {})),
  ]);
  assert.deepEqual(lastResults(bodies[1]!).map(block => [block.tool_use_id, block.is_error ?? false]), [['call_1', false], ['call_2', true]]);
  assert.deepEqual(events.flatMap(event => event.type === 'toolcall_end' ? [event.toolCall.id] : []), ['call_3']);
  assert.equal(result.stopReason, 'toolUse');
  assert.deepEqual(result.content.map(block => block.type === 'toolCall' ? block.id : block.type), ['call_3']);
});

test('a failed search becomes an error result instead of failing the reply', async () => {
  const { bodies, result, extra } = await run([
    message(500, 20, 'tool_use', toolUse(0, 'call_1', 'web_search', { query: 'q' })),
    message(900, 40, 'end_turn', text(0, 'I could not check that.')),
  ], { failing: true });
  assert.equal(lastResults(bodies[1]!)[0]!.is_error, true);
  assert.equal(result.stopReason, 'stop');
  assert.equal(extra.searches, 0);
});

test('stops offering server tools after four rounds that used them', async () => {
  const search = (id: string) => message(100, 10, 'tool_use', toolUse(0, id, 'web_search', { query: id }));
  const { bodies, extra } = await run([search('a'), search('b'), search('c'), search('d'), message(100, 10, 'end_turn', text(0, 'done'))]);
  assert.deepEqual(bodies.map(body => body.tools?.some(tool => tool.name === 'web_search') ?? false), [true, true, true, true, false]);
  assert.equal(extra.searches, 4);
});

test('turns thinking off for tool-less calls without offering server tools', async () => {
  const { bodies, result } = await (async () => {
    const sent: SentBody[] = [];
    const fetch = (async (_url: string, init: RequestInit) => {
      sent.push(JSON.parse(String(init.body)) as SentBody);
      return sse(message(10, 1, 'end_turn', text(0, 'ok')));
    }) as unknown as typeof globalThis.fetch;
    const stream = await createRuntimeStreamFn('key', fetch, serverTools([]))(model,
      normalizeContext({ systemPrompt: 's', messages: [{ role: 'user', content: 'sum', timestamp: 1 }], tools: [] }), {});
    return { bodies: sent, result: await stream.result() };
  })();
  assert.deepEqual(bodies[0]!.thinking, { type: 'disabled' });
  assert.equal(bodies[0]!.tools, undefined);
  assert.equal(result.stopReason, 'stop');
});

test('without server tools the request goes out unchanged', async () => {
  const sent: SentBody[] = [];
  const fetch = (async (_url: string, init: RequestInit) => {
    sent.push(JSON.parse(String(init.body)) as SentBody);
    return sse(message(10, 1, 'end_turn', text(0, 'ok')));
  }) as unknown as typeof globalThis.fetch;
  await (await createRuntimeStreamFn('key', fetch)(model,
    normalizeContext({ systemPrompt: 's', messages: [{ role: 'user', content: 'hi', timestamp: 1 }], tools }), {})).result();
  assert.deepEqual(sent[0]!.tools?.map(tool => tool.name), ['propose_plan']);
  assert.equal(sent[0]!.thinking, undefined);
});
