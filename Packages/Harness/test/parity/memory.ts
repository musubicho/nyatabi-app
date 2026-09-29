import { memoryInput } from '../../src/memory.ts';
import { type Fixture, Mismatch } from './support.ts';

export function checkMemory(fixture: Fixture): string[] {
  const m = new Mismatch();
  for (const call of fixture.calls) {
    if (call.kind !== 'memoryInput') continue;
    const job = call.input;
    m.equal(`${call.name} input`, memoryInput(job, call.ports.memories[job.ledgerId ?? 'user']), call.expected.input);
  }
  return m.failures;
}
