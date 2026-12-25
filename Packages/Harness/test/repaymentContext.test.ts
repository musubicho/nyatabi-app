import assert from 'node:assert/strict';
import { test } from 'node:test';
import { ledgerSections } from '../src/ledger/context.ts';
import type { LedgerReader } from '../src/ports.ts';

test('recent repayments carry their version, so a repayment can be put on a change card', async () => {
  const ledger = { id: 'L1', name: 'Osaka', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, startsOn: null, endsOn: null, timeZone: 'Asia/Tokyo' };
  const reader = {
    ledgerFacts: async () => ({
      ledger, exchangeRates: [], participants: [{ id: 'P1', name: 'Me', deletedAt: null }, { id: 'P2', name: 'Wang', deletedAt: null }],
      members: [{ participantId: 'P1', actorId: 'A1' }], places: [], expenses: [], plans: [],
      transfers: [{ id: 'T1', ledgerId: 'L1', fromParticipantId: 'P2', toParticipantId: 'P1', amountMinor: '3200', currency: 'JPY', occurredAt: '2026-12-25 04:00:00.000', version: '3', deletedAt: null }],
    }),
    conversation: async () => null,
  } as unknown as LedgerReader;
  const sections = await ledgerSections(reader, { now: Date.parse('2026-12-25T14:00:00+09:00'), locale: 'en-US', timeZone: 'Asia/Tokyo', actorId: 'A1' }, 'L1', 'C1');
  assert.match(sections.expenses!, /transfer T1 \(version 3\):/);
});
