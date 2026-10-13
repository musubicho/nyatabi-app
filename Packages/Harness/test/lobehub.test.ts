import assert from 'node:assert/strict';
import test from 'node:test';
import type { AssistantMessage, Context, Model } from '@earendil-works/pi-ai';
import { normalizeContext } from '@earendil-works/pi-ai/utils/transcript';
import { createRuntimeStreamFn } from '../src/agent/modelsRuntime.ts';

const model = {
  id: 'deepseek-v4-flash', name: 'DeepSeek V4 Flash', api: 'lobehub-webapi', provider: 'lobehub',
  baseUrl: 'https://app.lobehub.com', reasoning: false, input: ['text', 'image'],
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 }, contextWindow: 128_000, maxTokens: 8192,
} as unknown as Model<'openai-completions'>;

const context = normalizeContext({
  systemPrompt: '只生成卡片',
  messages: [{ role: 'user', content: [{ type: 'text', text: '晚饭 1200' }, { type: 'image', mimeType: 'image/jpeg', data: 'AAAA' }], timestamp: 1 }],
  tools: [{ name: 'propose_expense', description: 'card', parameters: { type: 'object', properties: {} } as never }],
} satisfies Context);

function stream(events: string[], status = 200) {
  const bytes = new TextEncoder().encode(events.join(''));
  return new Response(new ReadableStream({ start(controller) {
    for (const byte of bytes) controller.enqueue(new Uint8Array([byte]));
    controller.close();
  } }), { status, headers: { 'content-type': 'text/event-stream' } });
}

async function run(response: Response) {
  const requests: { url: string; init: RequestInit }[] = [];
  const fetch = (async (url: string, init: RequestInit) => {
    requests.push({ url, init });
    return response;
  }) as typeof globalThis.fetch;
  const events = createRuntimeStreamFn('oidc-token', fetch)(model, context, {});
  const result: AssistantMessage = await (await events).result();
  return { result, requests };
}

test('sends an OpenAI-shaped request to the LobeHub chat route with the OIDC token', async () => {
  const { requests } = await run(stream(['event: text\ndata: "好"\n\n', 'event: stop\ndata: "stop"\n\n']));
  assert.equal(requests[0]!.url, 'https://app.lobehub.com/webapi/chat/lobehub');
  const headers = requests[0]!.init.headers as Record<string, string>;
  assert.equal(headers['Oidc-Auth'], 'oidc-token');
  const body = JSON.parse(String(requests[0]!.init.body));
  assert.equal(body.model, 'deepseek-v4-flash');
  assert.equal(body.stream, true);
  assert.deepEqual(body.messages[0], { role: 'system', content: '只生成卡片' });
  assert.deepEqual(body.messages[1].content[1], { type: 'image_url', image_url: { url: 'data:image/jpeg;base64,AAAA' } });
  assert.equal(body.tools[0].function.name, 'propose_expense');
});

test('turns LobeHub text, reasoning, split tool arguments and usage into one assistant message', async () => {
  const { result } = await run(stream([
    'event: reasoning\ndata: "先看金额"\n\n',
    'event: text\ndata: "已生成"\n\n',
    'event: tool_calls\ndata: [{"index":0,"id":"call-1","type":"function","function":{"name":"propose_expense","arguments":"{\\"amount\\":"}}]\n\n',
    'event: tool_calls\ndata: [{"index":0,"function":{"arguments":"\\"1200\\"}"}}]\n\n',
    'event: usage\ndata: {"inputCacheMissTokens":8,"inputCachedTokens":2,"inputWriteCacheTokens":3,"totalInputTokens":13,"totalOutputTokens":5,"totalTokens":18,"cost":0.01}\n\n',
    'event: speed\ndata: {"duration":400,"latency":1000,"tps":12.5,"ttft":600}\n\n',
    'event: stop\ndata: "tool_calls"\n\n',
  ]));
  assert.equal(result.stopReason, 'toolUse');
  assert.deepEqual(result.content.map(block => block.type), ['thinking', 'text', 'toolCall']);
  const call = result.content[2] as { name: string; arguments: unknown; id: string };
  assert.equal(call.id, 'call-1');
  assert.equal(call.name, 'propose_expense');
  assert.deepEqual(call.arguments, { amount: '1200' });
  assert.deepEqual(
    { ...result.usage },
    { input: 8, output: 5, cacheRead: 2, cacheWrite: 3, totalTokens: 18, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0.01 }, ttftMs: 600, durationMs: 1000 },
  );
});

test('fractional LobeHub speed values become integer milliseconds', async () => {
  const { result } = await run(stream([
    'event: text\ndata: "ok"\n\n',
    'event: speed\ndata: {"duration":400.2,"latency":1000.6,"ttft":412.7}\n\n',
    'event: stop\ndata: "stop"\n\n',
  ]));
  const usage = result.usage as typeof result.usage & { ttftMs: number; durationMs: number };
  assert.equal(usage.ttftMs, 413);
  assert.equal(usage.durationMs, 1001);
});

test('a LobeHub usage event without cost carries zero cost and no speed', async () => {
  const { result } = await run(stream([
    'event: text\ndata: "好"\n\n',
    'event: usage\ndata: {"inputCacheMissTokens":457,"totalInputTokens":457,"totalOutputTokens":84,"totalTokens":541}\n\n',
    'event: stop\ndata: "stop"\n\n',
  ]));
  assert.equal(result.usage.input, 457);
  assert.equal(result.usage.cacheRead, 0);
  assert.equal(result.usage.cacheWrite, 0);
  assert.equal(result.usage.cost.total, 0);
  assert.equal('ttftMs' in result.usage, false);
});

test('reports LobeHub HTTP failures as codes the app translates', async () => {
  const { result } = await run(new Response('{"error":"InsufficientBudget"}', { status: 402 }));
  assert.equal(result.stopReason, 'error');
  assert.equal(result.errorMessage, 'lobehubQuota');
  const expired = await run(new Response('', { status: 401 }));
  assert.equal(expired.result.errorMessage, 'lobehubAuth');
});

test('surfaces an error event from the stream', async () => {
  const { result } = await run(stream(['event: text\ndata: "半"\n\n', 'event: error\ndata: {"message":"upstream failed"}\n\n']));
  assert.equal(result.stopReason, 'error');
  assert.match(result.errorMessage ?? '', /upstream failed/);
});

test('an agent session on a LobeHub model runs the card tool and finishes the turn', async () => {
  const { createAgentSession } = await import('../src/agent/session.ts');
  let requests = 0;
  const calls: unknown[] = [];
  const saved: string[] = [];
  const host = {
    fetch: (async () => ++requests === 1
      ? stream(['event: tool_calls\ndata: [{"index":0,"id":"call-1","type":"function","function":{"name":"propose_expense","arguments":"{\\"amount\\":\\"1200\\"}"}}]\n\n', 'event: stop\ndata: "tool_calls"\n\n'])
      : stream(['event: text\ndata: "已生成卡片"\n\n', 'event: stop\ndata: "stop"\n\n'])) as typeof globalThis.fetch,
    checkpoint: async (_identity: unknown, entry: { message: { role: string } }) => { saved.push(entry.message.role); },
    executeTool: async (call: unknown) => { calls.push(call); return { content: [{ type: 'text' as const, text: '{"status":"pending_confirmation"}' }], details: {} }; },
    onEvent: () => {},
  };
  const session = createAgentSession({
    conversationId: 'c', systemPrompt: '只生成卡片', model: model as never, apiKey: 'oidc-token',
    tools: [{ name: 'propose_expense', label: '记账卡片', description: 'card', parameters: { type: 'object', properties: { amount: { type: 'string' } }, required: ['amount'] } }],
  }, host as never);
  assert.deepEqual(await session.run('run-1', { id: 'u1', message: { role: 'user', content: '晚饭 1200', timestamp: 1 } }), { status: 'complete' });
  assert.equal(calls.length, 1);
  assert.deepEqual(saved, ['user', 'assistant', 'toolResult', 'assistant']);
});

for (const [name, amount, cost, ttftMs, durationMs] of [['tool-call', '1200', 0.000287, 554, 995], ['receipt-image', '210', 0.000643, 1014, 1861]] as const) {
  test(`a recorded LobeHub ${name} stream becomes one propose_expense call`, async () => {
    const recorded = await import('node:fs').then(fs => fs.readFileSync(new URL(`./fixtures/lobehub/${name}.sse`, import.meta.url), 'utf8'));
    const { result } = await run(stream([recorded]));
    assert.equal(result.stopReason, 'toolUse');
    const calls = result.content.filter(block => block.type === 'toolCall') as { name: string; arguments: Record<string, string> }[];
    assert.equal(calls.length, 1);
    assert.equal(calls[0]!.name, 'propose_expense');
    assert.match(calls[0]!.arguments.amount ?? '', new RegExp(`^${amount}(\\.00?)?$`));
    assert.ok(result.usage.input > 0);
    const usage = result.usage as typeof result.usage & { ttftMs: number; durationMs: number };
    assert.deepEqual([usage.cost.total, usage.ttftMs, usage.durationMs], [cost, ttftMs, durationMs]);
  });
}

test('runs without queueMicrotask, which the phone JavaScriptCore runtime lacks', async () => {
  const original = globalThis.queueMicrotask;
  // @ts-expect-error simulating the JSC global scope
  delete globalThis.queueMicrotask;
  try {
    const { result } = await run(stream(['event: text\ndata: "好"\n\n', 'event: stop\ndata: "stop"\n\n']));
    assert.equal(result.stopReason, 'stop');
  } finally {
    globalThis.queueMicrotask = original;
  }
});

test('keeps two tool calls apart when the provider sends both at index 0 with their own ids', async () => {
  const { result } = await run(stream([
    'event: tool_calls\ndata: [{"index":0,"id":"call-a","type":"function","function":{"name":"propose_expense","arguments":"{\\"amount\\":\\"10\\"}"}}]\n\n',
    'event: tool_calls\ndata: [{"index":0,"id":"call-b","type":"function","function":{"name":"propose_expense","arguments":"{\\"amount\\":\\"20\\"}"}}]\n\n',
    'event: stop\ndata: "tool_calls"\n\n',
  ]));
  const calls = result.content.filter(block => block.type === 'toolCall') as { id: string; arguments: unknown }[];
  assert.deepEqual(calls.map(call => [call.id, call.arguments]), [['call-a', { amount: '10' }], ['call-b', { amount: '20' }]]);
});
