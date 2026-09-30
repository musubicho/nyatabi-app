import { homeText, ledgerSections, proposalCardsText } from '../../src/ledger/context.ts';
import { clockText } from '../../src/ledger/trip.ts';
import { replayReader } from './replay.ts';
import { type Fixture, Mismatch } from './support.ts';

export async function checkContextText(fixture: Fixture): Promise<string[]> {
  const m = new Mismatch();
  for (const call of fixture.calls) {
    if (call.kind !== 'prepare' || call.input.afterTools) continue;
    const reader = replayReader(call.ports);
    const { input, env, expected } = call;
    const sections: Record<string, string | null> = input.scope === 'ledger'
      ? { ...await ledgerSections(reader, env, input.ledgerId, input.conversationId) }
      : { overview: await homeText(reader, env) };
    sections.cards = await proposalCardsText(reader, input.conversationId);
    for (const [name, text] of Object.entries(sections)) {
      const added = expected.contributions.find((c: any) => c.id === `ledger:${input.runId}:${name}`);
      if (added) m.equal(`${call.name} ledger-state:${name}`, text, added.content[0].text);
    }
    const clock = expected.contributions.find((c: any) => c.id === `session:${input.runId}:clock`);
    if (clock) {
      const ledger = input.scope === 'ledger' ? await reader.ledger(input.ledgerId) : null;
      m.equal(`${call.name} clock`, clockText(env, ledger), clock.content[0].text);
    }
  }
  return m.failures;
}
