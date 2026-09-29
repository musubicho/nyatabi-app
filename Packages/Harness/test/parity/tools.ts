import { validateTool } from '../../src/tools/validate.ts';
import { replayReader } from './replay.ts';
import { type Fixture, Mismatch } from './support.ts';

export async function checkTools(fixture: Fixture): Promise<string[]> {
  const m = new Mismatch();
  for (const call of fixture.calls) {
    if (call.kind !== 'tool') continue;
    const { input, env, expected } = call;
    try {
      const outcome = await validateTool(input.name, JSON.parse(input.arguments), { reader: replayReader(call.ports), env, conversationId: input.conversationId });
      m.equal(`${call.name}`, 'error' in outcome ? `error:${outcome.error}` : 'ok', expected.isError ? `error:${expected.text}` : 'ok');
    } catch (error) {
      m.failures.push(`${call.name} threw ${(error as Error).stack ?? error}`);
    }
  }
  return m.failures;
}
