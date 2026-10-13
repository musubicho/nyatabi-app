import { randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname } from 'node:path';
import type { ModelConfig } from '../src/configuration.ts';

export const apiKey = process.env.EVAL_API_KEY ?? process.env.DEEPSEEK_API_KEY ?? '';

const thinking = process.env.EVAL_THINKING;
if (thinking) {
  const send = globalThis.fetch;
  // pi-ai can only request summarized thinking, which adds latency, so the eval pins thinking and effort on the wire.
  globalThis.fetch = (input, init) => {
    const url = input instanceof Request ? input.url : String(input);
    if (typeof init?.body !== 'string' || !new URL(url).pathname.endsWith('/v1/messages')) return send(input, init);
    const body = JSON.parse(init.body);
    body.thinking = thinking === 'off' ? { type: 'disabled' } : { type: 'adaptive' };
    if (thinking !== 'off') body.output_config = { ...body.output_config, effort: thinking };
    return send(input, { ...init, body: JSON.stringify(body) });
  };
}

export const model: ModelConfig = {
  id: process.env.EVAL_MODEL ?? 'deepseek-flash',
  name: process.env.EVAL_MODEL ?? 'deepseek-flash',
  provider: process.env.EVAL_PROVIDER ?? 'deepseek',
  api: (process.env.EVAL_API ?? 'anthropic-messages') as ModelConfig['api'],
  baseUrl: process.env.EVAL_BASE_URL ?? 'https://api.deepseek.com/anthropic',
  reasoning: false,
  input: ['text', 'image'],
  contextWindow: Number(process.env.EVAL_CONTEXT_WINDOW ?? 1_000_000),
  maxTokens: Number(process.env.EVAL_MAX_TOKENS ?? 32_768),
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};

export function requireKey(): string {
  if (!apiKey) throw new Error('Set EVAL_API_KEY (or DEEPSEEK_API_KEY) to run a live eval');
  return apiKey;
}

export function save(path: string, value: unknown): void {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof value === 'string' ? value : JSON.stringify(value, null, 1));
}

// Google Maps terms forbid storing Maps content except place IDs, and the model's text is grounded on it, so only IDs and metrics persist.
export function withoutMapsContent(row: any): unknown {
  const { messages, reply, parsed, call, result, raw, places, ...rest } = row;
  return {
    ...rest,
    status: result?.status,
    usage: (messages ?? []).map((entry: any) => entry.message?.usage).filter(Boolean),
    recommendedIds: parsed?.recommendations?.map((item: any) => item.id),
    call: call && {
      arguments: call.arguments, request: call.request, requestedAt: call.requestedAt, status: call.status,
      durationMs: call.durationMs, error: call.error === undefined ? undefined : 'provider or transport error (body not stored)',
      placeIds: (call.places ?? []).map((place: any) => place.id), eligibleIds: call.eligibleIds,
    },
  };
}

export const tokyo = (iso: string) => Date.parse(`${iso}+09:00`);
export const stored = (ms: number) => new Date(ms).toISOString().replace('T', ' ').replace('Z', '');

export interface SyncPushAction {
  id: string;
  ledgerId: string;
  entity: string;
  entityId: string;
  payload: unknown;
}

export async function syncPush(baseURL: string, deviceToken: string, actions: SyncPushAction[], register: string[] = []) {
  const WebSocket = createRequire(new URL('../../../Server/package.json', import.meta.url))('ws');
  const ws = new WebSocket(`${baseURL.replace(/^http/, 'ws')}/api/sync/socket`, { headers: { authorization: `Bearer ${deviceToken}` } });
  const frames: any[] = [];
  let wake = () => {};
  ws.on('message', (raw: Buffer) => {
    frames.push(JSON.parse(raw.toString()));
    wake();
  });
  const next = async (match: (frame: any) => boolean) => {
    const deadline = Date.now() + 30_000;
    for (;;) {
      const index = frames.findIndex(match);
      if (index >= 0) return frames.splice(index, 1)[0];
      if (Date.now() > deadline || ws.readyState > 1) throw new Error(`sync socket closed or timed out; last frames ${JSON.stringify(frames.slice(-3))}`);
      await new Promise<void>((resolve) => {
        wake = resolve;
        setTimeout(resolve, 500);
      });
    }
  };
  await new Promise((resolve, reject) => {
    ws.once('open', resolve);
    ws.once('error', reject);
  });
  try {
    ws.send(JSON.stringify({ type: 'hello', ledgers: [], chatCursor: 0 }));
    await next((frame) => frame.type === 'ready');
    frames.length = 0;
    for (const ledgerId of register) {
      ws.send(JSON.stringify({ type: 'register', ledgerId, shared: false }));
      const reply = await next((frame) => frame.type === 'ledger' && frame.ledgerId === ledgerId);
      if (reply.state !== 'registered') throw new Error(`register ${ledgerId}: ${reply.state}`);
    }
    const msgId = randomUUID();
    ws.send(JSON.stringify({ type: 'push', msgId, actions }));
    const ack = await next((frame) => (frame.type === 'ack' && frame.msgId === msgId) || frame.type === 'error');
    if (ack.type === 'error') throw new Error(`push: ${JSON.stringify(ack)}`);
    return { accepted: ack.accepted as Array<{ id: string; seq: number }>, rejected: ack.rejected as Array<{ id: string; code: string }> };
  } finally {
    ws.close();
  }
}
