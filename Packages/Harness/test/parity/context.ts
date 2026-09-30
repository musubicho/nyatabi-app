import { homeText, ledgerSections, proposalCardsText, renderOverview } from '../../src/ledger/context.ts';
import { replayReader } from './replay.ts';
import { type Fixture, Mismatch } from './support.ts';

export async function checkContextText(fixture: Fixture): Promise<string[]> {
  const m = new Mismatch();
  for (const call of fixture.calls) {
    if (call.kind !== 'prepare' || call.input.afterTools) continue;
    const reader = replayReader(call.ports);
    const { input, env, expected } = call;
    let sections: Record<string, string | null>;
    if (input.scope === 'ledger') {
      const { overview, ...rest } = await ledgerSections(reader, env, input.ledgerId, input.conversationId);
      sections = { overview: renderOverview(overview), ...rest };
    } else {
      sections = { home: await homeText(reader, env) };
    }
    sections.cards = await proposalCardsText(reader, input.conversationId);
    for (const [name, text] of Object.entries(sections)) {
      const added = expected.contributions.find((c: any) => c.id === `ledger:${input.runId}:${name}`);
      if (added && !added.content[0].text.includes('update=') && !added.content[0].text.startsWith('<overview_update')) {
        m.equal(`${call.name} ledger-state:${name}`, text, added.content[0].text);
      }
    }
  }
  return m.failures;
}
