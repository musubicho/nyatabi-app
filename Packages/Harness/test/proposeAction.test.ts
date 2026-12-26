import assert from 'node:assert/strict';
import { test } from 'node:test';

import { cardSummary } from '../src/ledger/context.ts';
import { chatFunctions } from '../src/scenes/index.ts';
import { proposeActionTool } from '../src/tools/proposeAction.ts';
import { ProposalFailure } from '../src/tools/support/parse.ts';
import type { CardContext } from '../src/tools/support/sceneTool.ts';

const ledgers: Record<string, Record<string, unknown>> = {
  T1: { id: 'T1', name: '大阪 2026.09', startsOn: '2026-09-12', endsOn: '2026-09-15', archivedAt: null, deletedAt: null },
  L2: { id: 'L2', name: '日常开销', startsOn: null, endsOn: null, archivedAt: null, deletedAt: null },
  D3: { id: 'D3', name: '冲绳 2026.08', startsOn: '2026-08-01', endsOn: '2026-08-04', archivedAt: 1_780_000_000_000, deletedAt: null },
};
const reader = {
  ledger: async (id: string) => ledgers[id] ?? null,
  activeLedgers: async () => Object.values(ledgers).filter(ledger => ledger.archivedAt == null),
};

const propose = async (args: Record<string, unknown>, ledgerId: string | null = 'T1') => {
  const context = { scope: ledgerId ? 'ledger' : 'home', ledgerId, reader } as unknown as CardContext;
  try {
    return await proposeActionTool.card!(args, context);
  } catch (error) {
    if (error instanceof ProposalFailure) return { error: error.message };
    throw error;
  }
};
const error = async (args: Record<string, unknown>, ledgerId: string | null = 'T1') => ((await propose(args, ledgerId)) as { error?: string }).error ?? '';

test('a ledger chat acts on its own ledger; the home chat names an ongoing one and the card targets it', async () => {
  for (const action of ['export_excel', 'invite_link', 'share_itinerary', 'stop_itinerary_shares', 'mark_done']) {
    assert.deepEqual(await propose({ action }), { kind: 'actionProposal', targetLedgerId: null }, action);
  }
  assert.deepEqual(await propose({ action: 'export_excel', ledger: ' 日常开销 ' }, null), { kind: 'actionProposal', targetLedgerId: 'L2' });
  assert.match(await error({ action: 'export_excel' }, null), /give ledger/);
  assert.match(await error({ action: 'export_excel', ledger: '冲绳 2026.08' }, null), /No ongoing ledger is named/);
  assert.match(await error({ action: 'export_excel', ledger: '日常开销' }), /omit ledger/);
});

test('a completed ledger only exports or reopens, and reopening happens from its own chat', async () => {
  assert.deepEqual(await propose({ action: 'export_excel' }, 'D3'), { kind: 'actionProposal', targetLedgerId: null });
  assert.deepEqual(await propose({ action: 'reopen' }, 'D3'), { kind: 'actionProposal', targetLedgerId: null });
  for (const action of ['invite_link', 'share_itinerary', 'stop_itinerary_shares', 'mark_done']) {
    assert.match(await error({ action }, 'D3'), /completed/, action);
  }
  assert.match(await error({ action: 'reopen' }), /not completed/);
  assert.match(await error({ action: 'reopen', ledger: '大阪 2026.09' }, null), /own chat/);
});

test('itinerary links are for trips, and a day route takes a date inside the trip', async () => {
  assert.deepEqual(await propose({ action: 'share_itinerary', date: '2026-09-13' }), { kind: 'actionProposal', targetLedgerId: null });
  assert.match(await error({ action: 'share_itinerary', date: '2026-09-20' }), /2026-09-12 to 2026-09-15/);
  assert.match(await error({ action: 'share_itinerary', date: '2026-02-30' }), /YYYY-MM-DD/);
  assert.match(await error({ action: 'export_excel', date: '2026-09-13' }), /only for share_itinerary/);
  assert.match(await error({ action: 'share_itinerary' }, 'L2'), /trips/);
  assert.match(await error({ action: 'stop_itinerary_shares' }, 'L2'), /trips/);
});

test('actions outside the list are refused with the list', async () => {
  assert.match(await error({ action: 'delete' }), /export_excel, invite_link/);
});

test('both chats offer the card, and the completed-ledger chat keeps it', () => {
  for (const kind of ['home', 'ledger'] as const) {
    assert.ok(chatFunctions(kind).some(tool => tool.definition.name === 'propose_action'), kind);
  }
  assert.ok(chatFunctions('ledger', true, true).some(tool => tool.definition.name === 'propose_action'));
});

test('the cards list says which action and where', () => {
  assert.equal(cardSummary('actionProposal', JSON.stringify({ action: 'share_itinerary', date: '2026-09-13' })), 'share_itinerary 2026-09-13');
  assert.equal(cardSummary('actionProposal', JSON.stringify({ action: 'export_excel', ledger: '日常开销' })), 'export_excel → 日常开销');
});
