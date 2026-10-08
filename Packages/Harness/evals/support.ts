import { mkdirSync, writeFileSync } from 'node:fs';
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

export const tokyo = (iso: string) => Date.parse(`${iso}+09:00`);
export const stored = (ms: number) => new Date(ms).toISOString().replace('T', ' ').replace('Z', '');
