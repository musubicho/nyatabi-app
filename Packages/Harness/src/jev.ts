export interface JevConfig {
  apiKey: string;
  model: string;
  baseUrl: string;
}

export type JevQuestion = { type: 'noul'; instructions: string } | { type: 'choice'; instructions: string; criteria: Record<string, string> };
export type JevAnswer = { type: string; noul?: number; choice?: string; confidence?: number };

export class JevError extends Error {
  readonly status: number;

  constructor(status: number, detail: string) {
    super(`jev ${status}: ${detail.slice(0, 300)}`);
    this.status = status;
  }

  get retryable(): boolean {
    return this.status === 429 || this.status >= 500;
  }
}

export const JEV_LIMITS = { min: 0.7, metaMin: 0.3, routeTimeoutMs: 800, timeoutMs: 15_000 };

export interface JevCall {
  fetch: typeof globalThis.fetch;
  config: JevConfig;
  onTokens(tokens: number): void | Promise<void>;
}

export async function askJev(call: JevCall, state: string, questions: Record<string, JevQuestion>, signal: AbortSignal): Promise<Record<string, JevAnswer>> {
  const response = await call.fetch(`${call.config.baseUrl.replace(/\/$/, '')}/v1/systemone`, {
    method: 'POST',
    headers: { authorization: `Bearer ${call.config.apiKey}`, 'content-type': 'application/json' },
    body: JSON.stringify({ model: call.config.model, state, questions }),
    signal,
  });
  const text = await response.text();
  if (!response.ok) throw new JevError(response.status, text);
  const body = JSON.parse(text) as { answers: Record<string, JevAnswer>; usage?: { input_tokens?: number } };
  await call.onTokens(body.usage?.input_tokens ?? 0);
  return body.answers;
}
