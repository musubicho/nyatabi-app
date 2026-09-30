import { chatMiddleware, memoryMiddleware } from '../../src/context/middlewares.ts';
import { prepareContext } from '../../src/context/pipeline.ts';
import { userContext } from '../../src/context/tags.ts';
import type { SealRequest } from '../../src/ports.ts';
import { sortDeep } from './prompts.ts';
import { replayReader, replayStore } from './replay.ts';
import { type Fixture, Mismatch } from './support.ts';

function normalize(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(normalize);
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.entries(value).map(([key, item]) =>
      [key, key === 'timestamp' && typeof item === 'number' ? Math.round(item) : normalize(item)]));
  }
  return value;
}

export async function checkPipeline(fixture: Fixture): Promise<string[]> {
  const m = new Mismatch();
  for (const call of fixture.calls) {
    if (call.kind !== 'prepare') continue;
    const { input, env, expected } = call;
    const sealed: SealRequest[] = [];
    const store = replayStore(call, sealed);
    const reader = replayReader(call.ports);
    const scope = { kind: input.scope, ledgerId: input.ledgerId, defaultTargetId: input.defaultTargetId };
    const plan = call.compaction?.plan;
    try {
      const result = await prepareContext(store, {
        runId: input.runId, afterTools: input.afterTools, configurationKey: input.configurationKey, systemPrompt: input.systemPrompt,
        userContext: userContext(env), timeZone: env.timeZone, compaction: plan && call.compaction.summary ? { plan: { runId: input.runId, ...plan }, summary: call.compaction.summary, evaluatedAt: env.now } : undefined,
        middleware: input.afterTools ? [memoryMiddleware(store, reader)] : chatMiddleware(store, reader, env, scope, input.runId),
        newId: () => expected.sessionId,
      });
      m.equal(`${call.name} sessionId`, result.sessionId, expected.sessionId);
      m.equal(`${call.name} systemPrompt`, result.systemPrompt, expected.session.systemPrompt);
      m.equal(`${call.name} entries`, JSON.stringify(sortDeep(normalize(result.entries))), JSON.stringify(sortDeep(normalize(expected.entries))));
      const seal = sealed[0];
      if (seal) {
        m.equal(`${call.name} boundary`, seal.boundary, expected.boundary);
        m.equal(`${call.name} contributions`, JSON.stringify(sortDeep(seal.contributions)), JSON.stringify(sortDeep(expected.contributions)));
        if (seal.newSession) m.equal(`${call.name} newSession`, JSON.stringify(sortDeep(seal.newSession)), JSON.stringify(sortDeep(expected.session)));
      }
    } catch (error) {
      m.failures.push(`${call.name} threw ${(error as Error).stack ?? error}`);
    }
  }
  return m.failures;
}
