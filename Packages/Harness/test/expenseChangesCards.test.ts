import assert from 'node:assert/strict';
import { test } from 'node:test';
import { proposalCardsText } from '../src/ledger/context.ts';
import type { LedgerReader } from '../src/ports.ts';

const reader = (cards: unknown[]) => ({ proposalCards: async () => cards }) as unknown as LedgerReader;
const changes = [{ op: 'reimburse', expense_id: '1', version: '2' }, { op: 'reimburse', expense_id: '2', version: '2' }, { op: 'delete', expense_id: '3', version: '2' }];

test('an expense change card tells the agent what it asked for and what happened to it', async () => {
  const pending = await proposalCardsText(reader([{ id: '9', kind: 'expenseChanges', state: 'pending', payload: JSON.stringify({ changes }) }]), 'C1');
  assert.match(pending!, /card 9 \(expense changes, pending\): 3 changes: reimburse 2, delete 1/);
  const accepted = await proposalCardsText(reader([{ id: '9', kind: 'expenseChanges', state: 'accepted',
    payload: JSON.stringify({ changes, outcome: { applied: [0, 2], skipped: { 1: 'changed' }, undo: [], undone: false, undoSkipped: [] } }) }]), 'C1');
  assert.match(accepted!, /applied 2 of 3, 1 skipped/);
  const undone = await proposalCardsText(reader([{ id: '9', kind: 'expenseChanges', state: 'accepted',
    payload: JSON.stringify({ changes, outcome: { applied: [0, 2], skipped: {}, undo: [], undone: true, undoSkipped: [] } }) }]), 'C1');
  assert.match(undone!, /undone by the user/);
});
