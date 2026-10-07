import { Agent, type AgentOptions, type AgentMessage } from '@earendil-works/pi-agent-core';

// Adapted from Kansoku packages/core/src/ai/agents/agentSession.ts.
const NETWORK_RETRIES = 5;
const UNREACHABLE_RETRIES = 2;
const NETWORK_ERROR = /network|econnreset|etimedout|enotfound|econnrefused|eai_again|socket|fetch failed|undici|connection error|could not connect|\b(429|502|503|504)\b|rate.?limit|too many requests|cloud_unavailable|流式响应中断|上游断|暂时不可用|过于频繁/i;
// A gateway 5xx without the server's JSON error body, or no connection at all, means the server is down; backing off for half a minute only hides that.
const UNREACHABLE = /connection error|could not connect|enotfound|econnrefused|eai_again|\b50[234]\b(?![^{]*\{)/i;

export class AgentTimeoutError extends Error {}

function errorText(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

function waitForRetry(milliseconds: number, signal: AbortSignal): Promise<void> {
  return new Promise((resolve, reject) => {
    const abort = () => { clearTimeout(timer); reject(new Error('Aborted')); };
    const timer = setTimeout(() => { signal.removeEventListener('abort', abort); resolve(); }, milliseconds);
    signal.addEventListener('abort', abort, { once: true });
    if (signal.aborted) abort();
  });
}

/** Owns the entire turn, including backoff. Host persistence remains awaited by pi. */
export function createAgentSession(options: AgentOptions, onRetry?: () => void | Promise<void>) {
  const agent = new Agent(options);
  let active: AbortController | undefined;
  let done = false;

  function abort() {
    active?.abort();
    agent.abort();
  }

  async function runTurn(prompt?: string | AgentMessage, timeoutMs?: number): Promise<void> {
    if (active) throw new Error('Agent session turn already in flight');
    const controller = new AbortController();
    active = controller;
    done = false;
    let timedOut = false;
    const timer = timeoutMs != null && timeoutMs > 0 ? setTimeout(() => {
      timedOut = true;
      abort();
    }, timeoutMs) : undefined;
    try {
      for (let attempt = 0; ; attempt++) {
        if (controller.signal.aborted) throw new Error('Aborted');
        try {
          if (attempt === 0 && prompt !== undefined) {
            if (typeof prompt === 'string') await agent.prompt(prompt);
            else await agent.prompt(prompt);
          }
          else await agent.continue();
          if (controller.signal.aborted) throw new Error('Aborted');
          const last = agent.state.messages.at(-1);
          if (last?.role === 'assistant' && last.stopReason === 'aborted') throw new Error('Aborted');
          if (agent.state.errorMessage || (last?.role === 'assistant' && last.stopReason === 'error')) {
            throw new Error(agent.state.errorMessage || 'Model request failed');
          }
          return;
        } catch (error) {
          const text = errorText(error);
          if (controller.signal.aborted || /abort|\b(400|401|403)\b/i.test(text) || !NETWORK_ERROR.test(text)
              || attempt >= (UNREACHABLE.test(text) ? UNREACHABLE_RETRIES : NETWORK_RETRIES)) throw error;
          await onRetry?.();
          await waitForRetry(1000 * 2 ** attempt, controller.signal);
          // pi 0.85 refuses continue() after an assistant. Keep durable checkpoints,
          // but remove the failed response from the in-memory retry context only.
          const last = agent.state.messages.at(-1);
          if (last?.role === 'assistant' && last.stopReason === 'error') {
            agent.state.messages = agent.state.messages.slice(0, -1);
          }
        }
      }
    } catch (error) {
      if (timedOut) throw new AgentTimeoutError(`Timed out after ${timeoutMs}ms`);
      throw error;
    } finally {
      clearTimeout(timer);
      active = undefined;
      done = true;
    }
  }

  return { agent, runTurn, abort, isDone: () => done };
}
