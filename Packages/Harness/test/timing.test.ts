import assert from 'node:assert/strict';
import test from 'node:test';
import type { StreamFn } from '@earendil-works/pi-agent-core';
import { createAssistantMessageEventStream } from '@earendil-works/pi-ai/utils/event-stream';
import { timed } from '../src/agent/timing.ts';

const model = (cost = 0) => ({ cost: { input: cost, output: cost, cacheRead: 0, cacheWrite: 0 } }) as never;

function message(total: number) {
  return { role: 'assistant', content: [], usage: { input: 1, output: 1, cacheRead: 0, cacheWrite: 0, totalTokens: 2, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total } } } as never as import('@earendil-works/pi-ai').AssistantMessage;
}

async function measure(price: number, total: number, events: string[]) {
  let now = 1000;
  const inner: StreamFn = () => createAssistantMessageEventStream();
  const stream = await timed(inner, () => now)(model(price), {} as never);
  const output = message(total);
  const steps: Record<string, number> = { start: 0, text_delta: 250, done: 900 };
  for (const type of events) {
    now = 1000 + steps[type]!;
    stream.push({ type, ...(type === 'done' ? { reason: 'stop', message: output } : { partial: output }) } as never);
  }
  return output.usage as typeof output.usage & { ttftMs: number | null; durationMs: number; costUsd: number | null };
}

test('stamps request start, first delta and stream end', async () => {
  const usage = await measure(3, 0.002, ['start', 'text_delta', 'done']);
  assert.equal(usage.ttftMs, 250);
  assert.equal(usage.durationMs, 900);
  assert.equal(usage.costUsd, 0.002);
});

test('no delta means no ttft; an unpriced model with zero cost has no cost', async () => {
  const usage = await measure(0, 0, ['start', 'done']);
  assert.equal(usage.ttftMs, null);
  assert.equal(usage.costUsd, null);
});

test('a priced model that reports zero cost keeps the zero', async () => {
  assert.equal((await measure(3, 0, ['done'])).costUsd, 0);
});
