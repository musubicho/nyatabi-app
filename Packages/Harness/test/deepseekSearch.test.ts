import assert from 'node:assert/strict';
import test from 'node:test';
import type { Context, Model } from '@earendil-works/pi-ai';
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
  await (await createRuntimeStreamFn('key', fetch)(model, context, {})).result();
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
