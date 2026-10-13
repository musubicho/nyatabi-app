import assert from 'node:assert/strict';
import test from 'node:test';
import { setImmediate } from 'node:timers/promises';
import type { Model } from '@earendil-works/pi-ai';
import { createAgentSession, type SessionConfig, type SessionEvent, type SessionHost, type StoredMessage } from '../src/agent/session.ts';

const model: Model<'openai-completions'> = {
  id: 'fixture', name: 'fixture', api: 'openai-completions', provider: 'openai',
  baseUrl: 'https://fixture.invalid/v1', reasoning: false, input: ['text'],
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 }, contextWindow: 4096, maxTokens: 256,
};
const config: SessionConfig = {
  conversationId: 'ledger-chat', systemPrompt: 'Propose an expense, never claim it is booked.',
  model, apiKey: 'fixture-key', tools: [{
    name: 'propose_expense', label: '记账卡片', description: 'Create a pending proposal',
    parameters: { type: 'object', properties: { amount: { type: 'string' } }, required: ['amount'], additionalProperties: false },
  }],
};
const input = { id: 'user-1', message: { role: 'user' as const, content: '晚饭 12.50', timestamp: 1 } };
const toolResult = { content: [{ type: 'text' as const, text: '{"proposalId":"p1","status":"pending_confirmation"}' }], details: { proposalId: 'p1' } };

function sse(deltas: unknown[], finish = 'stop') {
  const chunks = [...deltas.map(delta => ({ delta, finish_reason: null })), { delta: {}, finish_reason: finish }];
  const text = chunks.map(choice => `data: ${JSON.stringify({ id: 'response', choices: [{ index: 0, ...choice }] })}\n\n`).join('') + 'data: [DONE]\n\n';
  // Exercise UTF-8 decoding across byte boundaries in the real provider.
  const bytes = new TextEncoder().encode(text);
  return new Response(new ReadableStream({ start(controller) {
    for (const byte of bytes) controller.enqueue(new Uint8Array([byte]));
    controller.close();
  } }), { headers: { 'content-type': 'text/event-stream' } });
}
function proposal(withText = true) {
  return sse([
    ...(withText ? [{ content: '先生成卡片。' }] : []),
    { tool_calls: [{ index: 0, id: 'call-1', type: 'function', function: { name: 'propose_expense', arguments: '{"amount":' } }] },
    { tool_calls: [{ index: 0, function: { arguments: '"12.50"}' } }] },
  ], 'tool_calls');
}
function harness(fetch: SessionHost['fetch']) {
  const saved: StoredMessage[] = [];
  const events: SessionEvent[] = [];
  const calls: Parameters<SessionHost['executeTool']>[0][] = [];
  const host: SessionHost = {
    fetch,
    checkpoint: async (_identity, entry) => { saved.push(structuredClone(entry)); },
    executeTool: async call => { calls.push(call); return toolResult; },
    onEvent: event => { events.push(structuredClone(event)); },
  };
  return { host, saved, events, calls };
}

test('real pi provider completes tools, awaits checkpoints, preserves message boundaries and restores', async () => {
  let requests = 0;
  const h = harness(async (url, init) => {
    assert.equal(String(url), 'https://fixture.invalid/v1/chat/completions');
    assert.equal(new Headers(init?.headers).get('authorization'), 'Bearer fixture-key');
    const body = JSON.parse(String(init?.body));
    assert.deepEqual(body.messages[0], { role: 'system', content: config.systemPrompt });
    assert.deepEqual(body.tools.map((tool: { function: { name: string } }) => tool.function.name), ['propose_expense']);
    if (++requests === 1) return proposal();
    assert.ok(body.messages.some((m: { role: string; content: string }) => m.role === 'tool' && m.content.includes('pending_confirmation')));
    if (requests === 2) assert.equal(h.saved.at(-1)?.message.role, 'toolResult');
    return sse([{ content: '东京 東京，等待确认。' }]);
  });
  const execute = h.host.executeTool;
  h.host.executeTool = async (call, signal) => {
    assert.equal(h.saved.at(-1)?.message.role, 'assistant');
    assert.equal(h.saved.at(-1)?.id, call.messageId);
    assert.deepEqual(call.arguments, { amount: '12.50' });
    return execute(call, signal);
  };
  const checkpoint = h.host.checkpoint;
  h.host.checkpoint = async (identity, entry) => {
    await new Promise(resolve => setTimeout(resolve, 1));
    await checkpoint(identity, entry);
  };
  const session = createAgentSession(config, h.host);
  assert.deepEqual(await session.run('run-1', input), { status: 'complete' });
  assert.equal(h.calls.length, 1);
  assert.equal(requests, 2);
  assert.deepEqual(h.saved.map(e => e.message.role), ['user', 'assistant', 'toolResult', 'assistant']);
  const segments = h.events.filter(e => e.type === 'segment');
  assert.equal(new Set(segments.map(e => e.messageId)).size, 2);
  assert.deepEqual(segments.map(e => [e.index, e.text]), [[0, '先生成卡片。'], [0, '东京 東京，等待确认。']]);
  assert.equal(h.events.at(-1)?.type, 'settled');
  const snapshot = session.messages;
  snapshot.length = 0;
  assert.equal(session.messages.length, 4);

  const restored = createAgentSession({ ...config, history: h.saved.slice(0, 3) }, h.host);
  assert.deepEqual(await restored.run('restored'), { status: 'complete' });
  assert.equal(h.calls.length, 1, 'completed tool must not execute again');
});

test('checkpoint failure prevents side effects and emits failed rather than success/abort', async () => {
  const h = harness(async () => proposal());
  h.host.checkpoint = async (_identity, entry) => {
    if (entry.message.role === 'assistant') throw new Error('disk full');
  };
  const session = createAgentSession(config, h.host);
  assert.deepEqual(await session.run('run', input), { status: 'failed', error: 'disk full' });
  assert.equal(h.calls.length, 0);
  assert.equal(session.busy, false);
  assert.deepEqual(h.events.at(-1), {
    conversationId: config.conversationId, runId: 'run', type: 'settled', result: { status: 'failed', error: 'disk full' },
  });
});

test('authentication failure is reported without retry even when pi resolves its prompt', async () => {
  let requests = 0;
  const h = harness(async () => {
    requests++;
    return new Response('{"error":{"message":"invalid credential"}}', { status: 401 });
  });
  const result = await createAgentSession(config, h.host).run('run', input);
  assert.equal(result.status, 'failed');
  assert.equal(requests, 1);
});

test('network retry continues after committed tools without replaying input or tool effects', async () => {
  let requests = 0;
  const h = harness(async (_url, init) => {
    requests++;
    if (requests === 1) return proposal();
    if (requests === 2) return new Response('{"error":{"message":"temporarily unavailable"}}', { status: 503 });
    const body = JSON.parse(String(init?.body));
    assert.equal(body.messages.filter((m: { role: string }) => m.role === 'user').length, 1);
    assert.equal(body.messages.filter((m: { role: string }) => m.role === 'tool').length, 1);
    return sse([{ content: '恢复完成。' }]);
  });
  assert.deepEqual(await createAgentSession(config, h.host).run('retry', input), { status: 'complete' });
  assert.equal(requests, 3);
  assert.equal(h.calls.length, 1);
  assert.equal(h.saved.filter(e => e.message.role === 'assistant' && e.message.stopReason === 'error').length, 1);
  assert.equal(new Set(h.saved.map(e => e.id)).size, h.saved.length);
  assert.equal(h.events.filter(e => e.type === 'settled').length, 1);
});

test('network backoff is exponential and gives up after five retries', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  let requests = 0;
  const h = harness(async () => {
    requests++;
    return new Response('{"error":{"message":"unavailable"}}', { status: 503 });
  });
  const running = createAgentSession(config, h.host).run('exhausted', input);
  await setImmediate();
  for (let attempt = 0; attempt < 5; attempt++) {
    assert.equal(requests, attempt + 1);
    t.mock.timers.tick(1000 * 2 ** attempt - 1);
    await setImmediate();
    assert.equal(requests, attempt + 1);
    t.mock.timers.tick(1);
    await setImmediate();
  }
  assert.equal((await running).status, 'failed');
  assert.equal(requests, 6);
});

test('a gateway error without the server body gives up after two retries and reports each one', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  let requests = 0;
  const h = harness(async () => {
    requests++;
    return new Response('<html>Application failed to respond</html>', { status: 502 });
  });
  const running = createAgentSession(config, h.host).run('down', input);
  await setImmediate();
  for (let attempt = 0; attempt < 2; attempt++) {
    t.mock.timers.tick(1000 * 2 ** attempt);
    await setImmediate();
  }
  assert.equal((await running).status, 'failed');
  assert.equal(requests, 3);
  assert.equal(h.events.filter(e => e.type === 'retry').length, 2);
});

test('abort and dispose interrupt backoff without issuing another request', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  for (const close of [false, true]) {
    let requests = 0;
    const h = harness(async () => {
      requests++;
      return new Response('{"error":{"message":"unavailable"}}', { status: 503 });
    });
    const session = createAgentSession(config, h.host);
    const running = session.run('cancel-retry', input);
    await setImmediate();
    assert.equal(requests, 1);
    await assert.rejects(session.run('other', { ...input, id: 'other' }), /already running/);
    if (close) session.dispose(); else session.abort('cancel-retry');
    assert.deepEqual(await running, { status: 'aborted' });
    t.mock.timers.tick(60_000);
    await setImmediate();
    assert.equal(requests, 1);
    if (close) await assert.rejects(session.run('closed', input), /closed/);
  }
});

test('checkpoint failures that look like network errors must not trigger a retry', async () => {
  let requests = 0;
  const h = harness(async () => { requests++; return proposal(); });
  h.host.checkpoint = async (_identity, entry) => {
    if (entry.message.role === 'assistant') throw new Error('network checkpoint unavailable');
  };
  assert.deepEqual(await createAgentSession(config, h.host).run('checkpoint', input), {
    status: 'failed', error: 'network checkpoint unavailable',
  });
  assert.equal(requests, 1);
  assert.equal(h.calls.length, 0);
});

test('turn timeout aborts transport and reports failure instead of user cancellation', async () => {
  let signal: AbortSignal | null | undefined;
  const h = harness(async (_url, init) => {
    signal = init?.signal;
    return new Promise<Response>((_resolve, reject) => {
      signal?.addEventListener('abort', () => reject(new Error('Aborted')), { once: true });
    });
  });
  const session = createAgentSession({ ...config, timeoutMs: 20 }, h.host);
  const result = await session.run('timeout', input);
  assert.equal(result.status, 'failed');
  assert.ok(result.status === 'failed' && result.error.includes('Timed out'));
  assert.equal(signal?.aborted, true);
  assert.equal(session.busy, false);
});

test('OpenRouter receives conversation affinity without leaking it to other providers', async () => {
  for (const baseUrl of ['https://openrouter.ai/api/v1', 'https://fixture.invalid/v1']) {
    const h = harness(async (_url, init) => {
      assert.equal(new Headers(init?.headers).get('x-session-id'), baseUrl.includes('openrouter.ai') ? config.conversationId : null);
      return sse([{ content: 'ok' }]);
    });
    assert.deepEqual(await createAgentSession({ ...config, model: { ...model, baseUrl } }, h.host).run('affinity', input), { status: 'complete' });
  }
});

test('abort reaches fetch, rejects concurrent runs and suppresses late display events', async () => {
  let receivedSignal: AbortSignal | undefined;
  let started!: () => void;
  const waiting = new Promise<void>(resolve => { started = resolve; });
  const h = harness(async (_url, init) => {
    receivedSignal = init?.signal ?? undefined;
    started();
    return new Promise<Response>((_resolve, reject) => {
      receivedSignal?.addEventListener('abort', () => reject(new DOMException('Aborted', 'AbortError')), { once: true });
    });
  });
  const session = createAgentSession(config, h.host);
  const running = session.run('run', input);
  await waiting;
  await assert.rejects(session.run('second', { ...input, id: 'user-2' }), /already running/);
  session.abort('stale-run');
  assert.equal(receivedSignal?.aborted, false);
  const eventCount = h.events.length;
  session.abort('run');
  assert.deepEqual(await running, { status: 'aborted' });
  assert.equal(receivedSignal?.aborted, true);
  assert.deepEqual(h.events.slice(eventCount).map(e => e.type), ['settled']);
  assert.equal(session.busy, false);
});

test('tool-only success is valid and tool errors are returned to the model', async () => {
  const h = harness(async () => proposal(false));
  h.host.executeTool = async () => ({ ...toolResult, terminate: true });
  assert.deepEqual(await createAgentSession(config, h.host).run('run', input), { status: 'complete' });
  assert.equal(h.saved.at(-1)?.message.role, 'toolResult');
  assert.equal(h.events.filter(e => e.type === 'segment').length, 0);

  let requests = 0;
  h.host.fetch = async (_url, init) => {
    if (++requests === 1) return proposal();
    assert.ok(String(init?.body).includes('Unknown payer'));
    return sse([{ content: '请确认付款人。' }]);
  };
  h.host.executeTool = async () => { throw new Error('Unknown payer'); };
  assert.deepEqual(await createAgentSession(config, h.host).run('another', input), { status: 'complete' });
  assert.ok(h.events.some(e => e.type === 'tool_end' && e.isError));
});

test('tool result checkpoint failure blocks the follow-up model request', async () => {
  let requests = 0;
  const h = harness(async () => { requests++; return proposal(); });
  const checkpoint = h.host.checkpoint;
  h.host.checkpoint = async (identity, entry) => {
    if (entry.message.role === 'toolResult') throw new Error('checkpoint unavailable');
    await checkpoint(identity, entry);
  };
  assert.deepEqual(await createAgentSession(config, h.host).run('run', input), {
    status: 'failed', error: 'checkpoint unavailable',
  });
  assert.equal(h.calls.length, 1);
  assert.equal(requests, 1);
});

test('abort during streamed text reaches transport and persists the partial response', async () => {
  let cancelled = false;
  const h = harness(async (_url, init) => new Response(new ReadableStream({
    start(controller) {
      controller.enqueue(new TextEncoder().encode('data: {"id":"stream","choices":[{"index":0,"delta":{"content":"等待\\n\\n继"},"finish_reason":null}]}\n\n'));
      init?.signal?.addEventListener('abort', () => {
        cancelled = true;
        controller.error(new DOMException('Aborted', 'AbortError'));
      }, { once: true });
    },
  }), { headers: { 'content-type': 'text/event-stream' } }));
  const session = createAgentSession(config, h.host);
  h.host.onEvent = event => {
    h.events.push(structuredClone(event));
    if (event.type === 'segment') session.abort(event.runId);
  };
  assert.deepEqual(await session.run('run', input), { status: 'aborted' });
  assert.equal(cancelled, true);
  assert.deepEqual(h.events.filter(e => e.type === 'segment').map(e => e.text), ['等待']);
  const last = h.saved.at(-1)?.message;
  assert.ok(last?.role === 'assistant' && last.stopReason === 'aborted');
  assert.ok(last.content.some(block => block.type === 'text' && block.text === '等待\n\n继'));
});

test('Anthropic provider uses native fetch and preserves streamed Unicode', async () => {
  const h = harness(async (url, init) => {
    assert.equal(new URL(String(url)).origin, 'https://fixture.invalid');
    assert.equal(new URL(String(url)).pathname, '/v1/messages');
    assert.equal(new Headers(init?.headers).get('x-api-key'), config.apiKey);
    const events = [
      { type: 'message_start', message: { id: 'msg', type: 'message', role: 'assistant', model: 'fixture', content: [], stop_reason: null, usage: { input_tokens: 1, output_tokens: 0 } } },
      { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } },
      { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: '等待确认。' } },
      { type: 'content_block_stop', index: 0 },
      { type: 'message_delta', delta: { stop_reason: 'end_turn' }, usage: { output_tokens: 2 } },
      { type: 'message_stop' },
    ];
    return new Response(events.map(e => `event: ${e.type}\ndata: ${JSON.stringify(e)}\n\n`).join(''), { headers: { 'content-type': 'text/event-stream' } });
  });
  const session = createAgentSession({ ...config, model: { ...model, compat: undefined, api: 'anthropic-messages', provider: 'anthropic', baseUrl: 'https://fixture.invalid' } }, h.host);
  assert.deepEqual(await session.run('run', input), { status: 'complete' });
  assert.deepEqual(h.events.filter(e => e.type === 'segment').map(e => e.text), ['等待确认。']);
});

test('segments split on <next/> across deltas and are numbered within a message', async () => {
  const h = harness(async () => sse([{ content: '在的。\n<ne' }, { content: 'xt/>\n有什么' }, { content: '事？' }]));
  assert.deepEqual(await createAgentSession(config, h.host).run('run', input), { status: 'complete' });
  const segments = h.events.filter(e => e.type === 'segment');
  assert.deepEqual(segments.map(e => [e.index, e.text]), [[0, '在的。'], [1, '有什么事？']]);
  const end = h.events.findIndex(e => e.type === 'message_end' && e.entry.message.role === 'assistant');
  assert.ok(h.events.lastIndexOf(segments.at(-1)!) < end, 'the last segment is flushed before message_end');
});

test('a new text block in the same message starts a new segment', async () => {
  const h = harness(async () => {
    const events = [
      { type: 'message_start', message: { id: 'msg', type: 'message', role: 'assistant', model: 'fixture', content: [], stop_reason: null, usage: { input_tokens: 1, output_tokens: 0 } } },
      { type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } },
      { type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: '我先查一下。' } },
      { type: 'content_block_stop', index: 0 },
      { type: 'content_block_start', index: 1, content_block: { type: 'text', text: '' } },
      { type: 'content_block_delta', index: 1, delta: { type: 'text_delta', text: '查到了。' } },
      { type: 'content_block_stop', index: 1 },
      { type: 'message_delta', delta: { stop_reason: 'end_turn' }, usage: { output_tokens: 2 } },
      { type: 'message_stop' },
    ];
    return new Response(events.map(e => `event: ${e.type}\ndata: ${JSON.stringify(e)}\n\n`).join(''), { headers: { 'content-type': 'text/event-stream' } });
  });
  const session = createAgentSession({ ...config, model: { ...model, compat: undefined, api: 'anthropic-messages', provider: 'anthropic', baseUrl: 'https://fixture.invalid' } }, h.host);
  assert.deepEqual(await session.run('run', input), { status: 'complete' });
  assert.deepEqual(h.events.filter(e => e.type === 'segment').map(e => [e.index, e.text]), [[0, '我先查一下。'], [1, '查到了。']]);
});

test('hooks transform context, override tool results and prepare the next model request', async () => {
  let requests = 0;
  const names: string[] = [];
  const h = harness(async (_url, init) => {
    const body = JSON.parse(String(init?.body));
    assert.ok(body.messages.some((m: { content: string }) => m.content === 'injected'));
    if (++requests === 1) return proposal();
    assert.equal(body.model, 'next-model');
    assert.ok(body.messages.some((m: { content: string }) => m.content === 'next-system'));
    assert.ok(body.messages.some((m: { role: string; content: string }) => m.role === 'tool' && m.content.includes('overridden')));
    return sse([{ content: 'done' }]);
  });
  h.host.hook = async request => {
    names.push(request.name);
    assert.equal(request.runId, 'hooks');
    if (request.name === 'transformContext') return [...request.context.messages,
      { role: 'user', content: 'injected', timestamp: 1 }];
    if (request.name === 'beforeToolCall') {
      assert.equal(h.saved.at(-1)?.id, request.call?.messageId);
      return null;
    }
    if (request.name === 'afterToolCall') return { result: { ...toolResult, content: [{ type: 'text', text: 'overridden' }] }, isError: false };
    if (request.name === 'shouldStopAfterTurn') return false;
    return { systemPrompt: 'next-system', model: { ...model, id: 'next-model' } };
  };
  const session = createAgentSession({ ...config, hooks: ['transformContext', 'beforeToolCall', 'afterToolCall', 'shouldStopAfterTurn', 'prepareNextTurn'] }, h.host);
  assert.deepEqual(await session.run('hooks', input), { status: 'complete' });
  assert.equal(requests, 2);
  assert.equal(h.calls.length, 1);
  assert.deepEqual(names, ['transformContext', 'beforeToolCall', 'afterToolCall', 'shouldStopAfterTurn', 'prepareNextTurn', 'transformContext', 'shouldStopAfterTurn']);
  assert.ok(!session.messages.some(e => e.message.role === 'user' && e.message.content === 'injected'), 'request-only context must not rewrite durable history');
});

test('blocking and graceful stopping hooks prevent tool effects and further requests', async () => {
  const h = harness(async () => proposal());
  h.host.hook = async request => request.name === 'beforeToolCall' ? { block: true, reason: 'denied' } : true;
  assert.deepEqual(await createAgentSession({ ...config, hooks: ['beforeToolCall', 'shouldStopAfterTurn'] }, h.host).run('blocked', input), { status: 'complete' });
  assert.equal(h.calls.length, 0);
  assert.equal(h.saved.at(-1)?.message.role, 'toolResult');
});

test('host hook failures fail closed without network retries or tool execution', async () => {
  for (const name of ['transformContext', 'beforeToolCall', 'afterToolCall', 'shouldStopAfterTurn', 'prepareNextTurn'] as const) {
    let requests = 0;
    const h = harness(async () => { requests++; return proposal(); });
    h.host.hook = async () => { throw new Error('network hook storage failure'); };
    assert.deepEqual(await createAgentSession({ ...config, hooks: [name] }, h.host).run(name, input), { status: 'failed', error: 'network hook storage failure' });
    assert.equal(requests, name === 'transformContext' ? 0 : 1);
    assert.equal(h.calls.length, ['transformContext', 'beforeToolCall'].includes(name) ? 0 : 1);
  }
});

test('next-turn model cannot escape the configured provider boundary', async () => {
  let requests = 0;
  const h = harness(async () => { requests++; return proposal(); });
  h.host.hook = async () => ({ model: { ...model, baseUrl: 'https://other.invalid/v1' } });
  const result = await createAgentSession({ ...config, hooks: ['prepareNextTurn'] }, h.host).run('origin', input);
  assert.equal(result.status, 'failed');
  assert.equal(requests, 1);
});

test('the last sentence of a text block is sent before the next block starts', async () => {
  let release!: () => void;
  const released = new Promise<void>(resolve => { release = resolve; });
  const sse = (e: object) => new TextEncoder().encode(`event: ${(e as { type: string }).type}\ndata: ${JSON.stringify(e)}\n\n`);
  const h = harness(async () => new Response(new ReadableStream({
    async start(controller) {
      controller.enqueue(sse({ type: 'message_start', message: { id: 'msg', type: 'message', role: 'assistant', model: 'fixture', content: [], stop_reason: null, usage: { input_tokens: 1, output_tokens: 0 } } }));
      controller.enqueue(sse({ type: 'content_block_start', index: 0, content_block: { type: 'text', text: '' } }));
      controller.enqueue(sse({ type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: '我先查一下。' } }));
      controller.enqueue(sse({ type: 'content_block_stop', index: 0 }));
      await released;
      controller.enqueue(sse({ type: 'content_block_start', index: 1, content_block: { type: 'text', text: '' } }));
      controller.enqueue(sse({ type: 'content_block_delta', index: 1, delta: { type: 'text_delta', text: '查到了。' } }));
      controller.enqueue(sse({ type: 'content_block_stop', index: 1 }));
      controller.enqueue(sse({ type: 'message_delta', delta: { stop_reason: 'end_turn' }, usage: { output_tokens: 2 } }));
      controller.enqueue(sse({ type: 'message_stop' }));
      controller.close();
    },
  }), { headers: { 'content-type': 'text/event-stream' } }));
  const onEvent = h.host.onEvent;
  h.host.onEvent = event => {
    if (event.type === 'segment') release();
    return onEvent(event);
  };
  const session = createAgentSession({ ...config, model: { ...model, compat: undefined, api: 'anthropic-messages', provider: 'anthropic', baseUrl: 'https://fixture.invalid' } }, h.host);
  assert.deepEqual(await session.run('run', input), { status: 'complete' });
  assert.deepEqual(h.events.filter(e => e.type === 'segment').map(e => [e.index, e.text]), [[0, '我先查一下。'], [1, '查到了。']]);
});

test('tool calls stream pruned argument drafts, throttled per call, before the tool starts', async t => {
  t.mock.timers.enable({ apis: ['Date'], now: 0 });
  const steps: [number, string][] = [[0, ''], [0, '{"amo'], [0, 'unt":"1'], [50, '2'], [60, '.5'], [200, '"'], [0, '}']];
  const chunks = steps.map(([gap, args], index) => [gap, { tool_calls: [{ index: 0,
    ...(index === 0 ? { id: 'call-1', type: 'function', function: { name: 'propose_expense', arguments: args } } : { function: { arguments: args } }) }] }] as const);
  const encoder = new TextEncoder();
  const frame = (choice: object) => encoder.encode(`data: ${JSON.stringify({ id: 'response', choices: [{ index: 0, ...choice }] })}\n\n`);
  let requests = 0;
  const h = harness(async () => {
    if (++requests > 1) return sse([{ content: 'ok' }]);
    let next = 0;
    return new Response(new ReadableStream({ async pull(controller) {
      await setImmediate();
      if (next === chunks.length) {
        controller.enqueue(frame({ delta: {}, finish_reason: 'tool_calls' }));
        controller.enqueue(encoder.encode('data: [DONE]\n\n'));
        return controller.close();
      }
      const [gap, delta] = chunks[next++];
      t.mock.timers.tick(gap);
      controller.enqueue(frame({ delta, finish_reason: null }));
    } }, { highWaterMark: 0 }), { headers: { 'content-type': 'text/event-stream' } });
  });
  assert.deepEqual(await createAgentSession(config, h.host).run('draft', input), { status: 'complete' });
  const drafts = h.events.filter(e => e.type === 'tool_draft');
  assert.deepEqual(drafts.map(e => e.arguments), [null, { amount: '1' }, { amount: '12.5' }]);
  assert.ok(drafts.every(e => e.name === 'propose_expense' && e.index === 0 && e.toolCallId === 'call-1' && e.messageId === 'draft:1'));
  const types = h.events.map(e => e.type);
  assert.ok(types.lastIndexOf('tool_draft') < types.indexOf('tool_start'));
});
