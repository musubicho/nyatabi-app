import type { ExpenseRows, LedgerFacts, LedgerReader } from '../../src/ports.ts';

export function expense(id: string, amount = '10000', currency = 'CNY', occurredAt = '2026-10-03 16:00:00.000'): ExpenseRows {
  return {
    expense: { id, ledgerId: '1', merchant: 'Dinner', currency, category: 'food', occurredAt, timeZone: 'Asia/Tokyo', note: null },
    lines: [{ id: `${id}1`, kind: 'item', name: 'Dinner', amountMinor: amount, quantity: '1', sortOrder: '0', splitRule: 'weighted' }],
    consumers: [{ lineId: `${id}1`, participantId: '11', weight: '1' }, { lineId: `${id}1`, participantId: '12', weight: '1' }],
    payments: [{ participantId: '11', amountMinor: amount }],
  };
}

export function analysisFacts(): LedgerFacts {
  const treated = expense('100');
  treated.expense.placeId = '31';
  treated.expense.planId = '41';
  treated.lines.push(
    { id: '1002', kind: 'tax', name: 'Tax', amountMinor: '1000', quantity: '1', sortOrder: '1', splitRule: 'proportional' },
    { id: '1003', kind: 'discount', name: 'Discount', amountMinor: '-1000', quantity: '1', sortOrder: '2', splitRule: 'proportional' },
  );
  treated.consumers = [{ lineId: '1001', participantId: '11', weight: '0' }, { lineId: '1001', participantId: '12', weight: '2' }];
  treated.payments = [{ participantId: '11', amountMinor: '3000' }, { participantId: '12', amountMinor: '7000' }];
  const split = expense('101', '101', 'CNY', '2026-10-04 03:00:00.000');
  split.expense.category = null;
  const yen = expense('102', '300', 'JPY', '2026-10-03 14:59:59.000');
  const deleted = expense('103', '999999');
  deleted.expense.deletedAt = '2026-10-04 00:00:00.000';
  return {
    ledger: { id: '1', name: 'Analysis trip', defaultCurrency: 'CNY', settlementCurrency: 'CNY', timeZone: 'Asia/Tokyo', startsOn: null, endsOn: null },
    exchangeRates: [],
    participants: [{ id: '11', name: 'Alice' }, { id: '12', name: 'Bob' }],
    members: [{ participantId: '11', actorId: '21' }],
    expenses: [treated, split, yen, deleted],
    transfers: [{ id: '201', fromParticipantId: '12', toParticipantId: '11', currency: 'CNY', amountMinor: '50000', occurredAt: '2026-10-04 00:00:00.000' }],
    places: [{ id: '31', name: 'Café', branch: 'Central', address: '1 Example Road' }],
    plans: [{ id: '41', title: 'Dinner plan' }],
  };
}

export function analysisContext(facts = analysisFacts()) {
  const reader: LedgerReader = {
    ledgerFacts: async id => id === '1' ? facts : null,
    ledger: async id => id === '1' ? facts.ledger : null,
    activeLedgers: async () => [facts.ledger], profile: async () => ({ displayName: 'Alice' }),
    conversation: async id => ({ id, scope: 'ledger', ledgerId: '1' }),
    pendingReceiptIds: async () => [], receipt: async () => null, chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
  };
  return { reader, ledgerId: '1', conversationId: '2', env: { now: Date.parse('2026-10-04T09:00:00Z'), locale: 'en-US', timeZone: 'UTC', actorId: '21' } };
}
