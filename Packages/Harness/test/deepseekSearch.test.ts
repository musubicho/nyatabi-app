import assert from 'node:assert/strict';
import test from 'node:test';
import type { Context, Model } from '@earendil-works/pi-ai';
import { normalizeContext } from '@earendil-works/pi-ai/utils/transcript';
import { createRuntimeStreamFn } from '../src/agent/modelsRuntime.ts';

const model = {
  id: 'deepseek-flash', name: 'deepseek-flash', api: 'anthropic-messages', provider: 'deepseek',
  baseUrl: 'https://api.deepseek.com/anthropic', reasoning: false, input: ['text', 'image'],
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 }, contextWindow: 200_000, maxTokens: 32_768,
} as unknown as Model<'anthropic-messages'>;

const tools = [{ name: 'propose_plan', description: 'card', parameters: { type: 'object', properties: {} } as never }];

async function sent(context: Context) {
  const bodies: { tools?: { name: string; type?: string }[]; thinking?: { type: string } }[] = [];
  const fetch = (async (_url: string, init: RequestInit) => {
    bodies.push(JSON.parse(String(init.body)));
    const events = [
      'event: message_start\ndata: {"type":"message_start","message":{"id":"m","model":"deepseek-flash","usage":{"input_tokens":1,"output_tokens":0}}}\n\n',
      'event: message_delta\ndata: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":1}}\n\n',
      'event: message_stop\ndata: {"type":"message_stop"}\n\n',
    ];
    return new Response(events.join(''), { status: 200, headers: { 'content-type': 'text/event-stream' } });
  }) as typeof globalThis.fetch;
  await (await createRuntimeStreamFn('key', fetch)(model, normalizeContext(context), {})).result();
  return bodies[0]!;
}

test('adds DeepSeek native web search next to the agent tools', async () => {
  const body = await sent({ systemPrompt: 's', messages: [{ role: 'user', content: '下雨去哪', timestamp: 1 }], tools });
  assert.deepEqual(body.tools?.map(tool => tool.name), ['propose_plan', 'web_search']);
  assert.equal(body.tools?.at(-1)?.type, 'web_search_20250305');
  assert.equal(body.thinking, undefined);
});

test('turns thinking off for tool-less calls such as memory and compaction, without web search', async () => {
  const body = await sent({ systemPrompt: 's', messages: [{ role: 'user', content: '总结', timestamp: 1 }], tools: [] });
  assert.equal(body.tools?.some(tool => tool.name === 'web_search') ?? false, false);
  assert.deepEqual(body.thinking, { type: 'disabled' });
});

test('keeps the usage of the request itself apart from the tokens web search added', async () => {
  const events = [
    'event: message_start\ndata: {"type":"message_start","message":{"id":"m","model":"deepseek-flash","usage":{"input_tokens":269,"cache_read_input_tokens":5248,"output_tokens":0}}}\n\n',
    'event: content_block_start\ndata: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}\n\n',
    'event: content_block_delta\ndata: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"好"}}\n\n',
    'event: content_block_stop\ndata: {"type":"content_block_stop","index":0}\n\n',
    'event: message_delta\ndata: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"input_tokens":17958,"cache_read_input_tokens":11008,"output_tokens":900,"server_tool_use":{"web_search_requests":2}}}\n\n',
    'event: message_stop\ndata: {"type":"message_stop"}\n\n',
  ].join('');
  const cut = 150;
  const fetch = (async () => new Response(new ReadableStream({
    start(controller) {
      controller.enqueue(new TextEncoder().encode(events.slice(0, cut)));
      controller.enqueue(new TextEncoder().encode(events.slice(cut)));
      controller.close();
    },
  }), { status: 200, headers: { 'content-type': 'text/event-stream' } })) as unknown as typeof globalThis.fetch;
  const message = await (await createRuntimeStreamFn('key', fetch)(model, normalizeContext({ systemPrompt: 's', messages: [{ role: 'user', content: '附近去哪', timestamp: 1 }], tools }), {})).result();
  assert.deepEqual([message.usage.input, message.usage.cacheRead], [17958, 11008]);
  assert.deepEqual((message.usage as unknown as { request: unknown }).request, { input: 269, cacheRead: 5248, cacheWrite: 0 });
  assert.equal((message.usage as unknown as { searches: number }).searches, 2);
});
