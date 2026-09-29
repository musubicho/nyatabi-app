import { formatISO8601 } from '../../src/format.ts';
import { homeText, ledgerScopeText, proposalCardsText } from '../../src/ledger/context.ts';
import { replayReader } from './replay.ts';
import { type Fixture, Mismatch } from './support.ts';

export async function checkContextText(fixture: Fixture): Promise<string[]> {
  const m = new Mismatch();
  for (const call of fixture.calls) {
    if (call.kind !== 'prepare') continue;
    const reader = replayReader(call.ports);
    const { input, env, expected } = call;
    const added = expected.contributions.find((c: any) => c.id === `ledger:${input.runId}`);
    if (added && !input.afterTools) {
      const state = input.scope === 'ledger'
        ? await ledgerScopeText(reader, env, input.ledgerId, input.conversationId)
        : await homeText(reader, env, input.defaultTargetId);
      const text = `${state}\n现有记账卡片状态：\n${await proposalCardsText(reader, input.conversationId)}`;
      m.equal(`${call.name} ledger-state`, text, added.content[0].text);
    }
    const clock = expected.contributions.find((c: any) => c.source === 'harness.clock');
    if (clock && !input.afterTools) {
      m.equal(`${call.name} clock`, `Session 开始时间：${formatISO8601(env.now, env.timeZone)}；时区：${env.timeZone}。这不是后续轮次的当前时间。`, clock.content[0].text);
    }
  }
  return m.failures;
}
