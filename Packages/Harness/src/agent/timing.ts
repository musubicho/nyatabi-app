import type { StreamFn } from '@earendil-works/pi-agent-core';

const FIRST_DELTA = new Set(['text_delta', 'thinking_delta', 'toolcall_delta']);

export function timed(inner: StreamFn, clock: () => number = Date.now): StreamFn {
  return async (model, context, options) => {
    const startedAt = clock();
    const stream = await inner(model, context, options);
    let firstAt: number | null = null;
    const push = stream.push.bind(stream);
    stream.push = event => {
      if (firstAt === null && FIRST_DELTA.has(event.type)) firstAt = clock();
      if (event.type === 'done' || event.type === 'error') {
        const message = event.type === 'done' ? event.message : event.error;
        const usage = message.usage as typeof message.usage & { ttftMs?: number | null; durationMs?: number | null; costUsd?: number | null };
        const priced = Object.values(model.cost).some(price => price > 0);
        usage.ttftMs ??= firstAt === null ? null : firstAt - startedAt;
        usage.durationMs ??= clock() - startedAt;
        usage.costUsd ??= priced || usage.cost.total > 0 ? usage.cost.total : null;
      }
      push(event);
    };
    return stream;
  };
}
