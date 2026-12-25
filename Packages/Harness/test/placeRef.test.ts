import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { LedgerReader, Row } from '../src/ports.ts';
import type { TurnState } from '../src/tools/support/sceneTool.ts';
import { validateTool } from './support/validateTool.ts';

const ledger: Row = { id: 'L1', name: '大阪', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-12-23', endsOn: '2026-12-27', timeZone: 'Asia/Tokyo' };
const reader: LedgerReader = {
  ledgerFacts: async () => ({ ledger, exchangeRates: [], participants: [{ id: 'U1', name: '我', deletedAt: null }], members: [{ participantId: 'U1', actorId: 'A1' }],
    places: [], expenses: [], transfers: [], plans: [] }),
  activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => null,
  conversation: async (id: string) => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
  chatHistory: async () => ({ messages: [], hasMore: false }), referenceMessages: async () => [], proposalCards: async () => [],
} as never;
const env = { now: Date.parse('2026-12-25T05:00:00Z'), actorId: 'A1', locale: 'zh-CN', timeZone: 'Asia/Tokyo' };
const turn = (): TurnState => ({ nearbySearched: false, places: [
  { ref: 1, provider: 'apple', placeId: 'apple-1', name: 'Ichiran', address: '道頓堀 1', latitude: 34.668, longitude: 135.501 },
  { ref: 2, provider: 'apple', name: 'Arabica', latitude: 35.004, longitude: 135.779 },
  { ref: 3, provider: 'google', placeId: 'G3', name: 'Google Cafe', near: { latitude: 34.67, longitude: 135.5 } },
] });
const expense = (place: unknown) => ({ merchant: 'Ichiran', amount: '1200', currency: 'JPY', payer: '我', place });
const check = (name: string, args: unknown, state: TurnState | undefined = turn()) =>
  validateTool(name, args, { reader, env, conversationId: 'C1', turn: state }) as Promise<{ places?: Record<string, unknown>; error?: string; kind?: string }>;

test('a place ref attaches the place the phone found, coordinates and all', async () => {
  const outcome = await check('propose_expense', expense({ name: 'Ichiran', ref: 1 }));
  assert.equal(outcome.kind, 'proposal');
  assert.deepEqual(outcome.places, { place: { provider: 'apple', placeId: 'apple-1', name: 'Ichiran', address: '道頓堀 1', latitude: 34.668, longitude: 135.501 } });
  const plain = await check('propose_expense', expense({ name: 'Arabica', ref: 2 }));
  assert.deepEqual(plain.places, { place: { provider: 'apple', name: 'Arabica', latitude: 35.004, longitude: 135.779 } });
});

test('a Google place keeps only its id and the search centre', async () => {
  const outcome = await check('propose_expense', expense({ name: 'Google Cafe', ref: 3 }));
  assert.deepEqual(outcome.places, { place: { provider: 'google', placeId: 'G3', near: { latitude: 34.67, longitude: 135.5 } } });
});

test('a ref the app cannot attach (from an earlier message\'s list, or made up) is refused', async () => {
  const outcome = await check('propose_expense', expense({ name: 'Somewhere', ref: 9 }));
  assert.match(outcome.error!, /place\.ref 9/);
  assert.match(outcome.error!, /omit ref/);
  assert.match((await check('propose_expense', expense({ name: 'X', ref: 1 }), { nearbySearched: false })).error!, /place\.ref 1/);
});

test('a recovered call with a ref the new turn no longer has keeps the card and attaches nothing', async () => {
  const outcome = await check('propose_expense', expense({ name: 'Somewhere', ref: 9 }), { nearbySearched: false, recovering: true, places: [] });
  assert.equal(outcome.error, undefined);
  assert.equal(outcome.places, undefined);
});

test('a recovered call never attaches a place, even when its ref is in the rebuilt list', async () => {
  const outcome = await check('propose_expense', expense({ name: 'Ichiran', ref: 1 }), { ...turn(), recovering: true });
  assert.equal(outcome.error, undefined);
  assert.equal(outcome.places, undefined);
});

test('no ref attaches nothing', async () => {
  const outcome = await check('propose_expense', expense({ name: 'Ichiran' }));
  assert.equal(outcome.error, undefined);
  assert.equal(outcome.places, undefined);
});

test('plans and bookings attach by ref per item', async () => {
  const plans = await check('propose_plans', { plans: [
    { kind: 'meal', title: 'Ichiran', place: { name: 'Ichiran', area: '大阪', ref: 1 } },
    { kind: 'sight', title: 'Castle', place: { name: 'Castle', area: '大阪' } },
    { kind: 'meal', title: 'Cafe', place: { name: 'Google Cafe', area: '大阪', ref: 3 } },
  ] });
  assert.deepEqual(Object.keys(plans.places!).sort(), ['plans/0/place', 'plans/2/place']);
  const booking = await check('propose_booking', {
    booking: { kind: 'meal', title: 'Ichiran', startDate: '2026-12-25', place: { name: 'Ichiran', ref: 1 } },
    payment: { merchant: 'Ichiran', amount: '1200', currency: 'JPY', payer: '我', place: { name: 'Ichiran', ref: 1 } },
  });
  assert.equal(booking.error, undefined);
  assert.deepEqual(Object.keys(booking.places!).sort(), ['booking/place', 'payment/place']);
});
