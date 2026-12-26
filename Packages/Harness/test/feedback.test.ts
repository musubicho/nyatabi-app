import assert from 'node:assert/strict';
import { test } from 'node:test';

import { cardSummary, proposalCardsText } from '../src/ledger/context.ts';
import { chatFunctions } from '../src/scenes/index.ts';
import { feedbackTool } from '../src/tools/feedback.ts';
import { ProposalFailure } from '../src/tools/support/parse.ts';
import type { CardContext } from '../src/tools/support/sceneTool.ts';

const cards = [{ id: '32480352512734278', kind: 'planChanges', targetLedgerName: null, state: 'accepted', payload: '{}' }];
const report = (extra: Record<string, unknown> = {}) => ({
  title: '改地点卡片显示已更新，地点没变', happened: '确认了改行程卡片', expected: '地点改成外贸路 8 号', actual: '地点没变', cards: ['32480352512734278'], ...extra,
});
const send = async (args: unknown) => {
  const context = { scope: 'ledger', ledgerId: 'L1', conversationId: 'C1', reader: { proposalCards: async () => cards } } as unknown as CardContext;
  try {
    return await feedbackTool.card!(args, context);
  } catch (error) {
    if (error instanceof ProposalFailure) return { error: error.message };
    throw error;
  }
};
const error = async (args: unknown) => ((await send(args)) as { error?: string }).error ?? '';

test('a report becomes a feedback card the user sends', async () => {
  assert.deepEqual(await send(report()), { kind: 'feedback', targetLedgerId: null });
  assert.deepEqual(await send(report({ cards: undefined })), { kind: 'feedback', targetLedgerId: null });
  assert.equal(cardSummary('feedback', JSON.stringify(report())), '改地点卡片显示已更新，地点没变');
});

test('a report needs a short title, the three parts, and only cards from this chat', async () => {
  assert.match(await error(report({ title: ' ' })), /title/);
  assert.match(await error(report({ title: '很'.repeat(81) })), /80/);
  assert.match(await error(report({ actual: '' })), /actual/);
  assert.match(await error(report({ cards: ['999'] })), /999/);
  assert.match(await error(report({ cards: ['1', '2', '3', '4', '5', '6'] })), /5/);
});

test('only code-mode one-to-one chats have it, completed ledgers included', () => {
  for (const kind of ['home', 'ledger', 'trip'] as const) {
    assert.ok(chatFunctions(kind).some(tool => tool.definition.name === 'feedback'), kind);
    assert.ok(chatFunctions(kind, true, true).some(tool => tool.definition.name === 'feedback'), `${kind} read-only`);
    assert.ok(!chatFunctions(kind, true, false, false, 'classic').some(tool => tool.definition.name === 'feedback'), `${kind} classic`);
  }
  assert.ok(!chatFunctions('group').some(tool => tool.definition.name === 'feedback'));
  assert.ok(feedbackTool.readOnly);
});

test('a sent feedback card reads as sent in <cards>, not accepted', async () => {
  const reader = { proposalCards: async () => [{ id: '7', kind: 'feedback', state: 'accepted', payload: JSON.stringify(report()) }] } as never;
  assert.match(await proposalCardsText(reader, 'c') ?? '', /card 7 \(feedback report, sent\)/);
});
