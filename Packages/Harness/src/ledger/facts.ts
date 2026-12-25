import { convertMinor, compareSwiftStrings } from '../format.ts';
import { computeBalances } from '../journal.ts';
import type { LedgerFacts, Row } from '../ports.ts';

export interface ActivityRow {
  id: string;
  kind: 'expense' | 'transfer';
  merchant: string;
  occurredAt: string;
  timeZone: string | null;
  currency: string;
  totalMinor: bigint;
  payerNames: string;
  consumerCount: number;
  placeName: string | null;
  placeBranch: string | null;
  placeAddress: string | null;
  planTitle: string | null;
  // Repayments have no read tool, so the change card copies their version from here.
  version?: string;
}

const text = (row: Row, key: string): string => row[key] as string;
const optional = (row: Row | undefined, key: string): string | null => (row?.[key] ?? null) as string | null;

export function liveParticipants(facts: LedgerFacts): Row[] {
  return facts.participants.filter(row => row.deletedAt == null);
}

export const isGuest = (row: Row): boolean => row.isGuest === true || row.isGuest === 1 || row.isGuest === '1';

export function myParticipantId(facts: LedgerFacts, actorId: string): string | null {
  return (facts.members.find(row => row.actorId === actorId)?.participantId as string | undefined) ?? null;
}

function names(facts: LedgerFacts): Map<string, string> {
  return new Map(facts.participants.map(row => [text(row, 'id'), text(row, 'name')]));
}

export function activity(facts: LedgerFacts): ActivityRow[] {
  const name = names(facts);
  const places = new Map(facts.places.map(row => [text(row, 'id'), row]));
  const plans = new Map((facts.plans ?? []).filter(row => row.deletedAt == null).map(row => [text(row, 'id'), text(row, 'title')]));
  const rows: ActivityRow[] = facts.expenses.map(({ expense, lines, consumers, payments }) => {
    const place = expense.placeId == null ? undefined : places.get(text(expense, 'placeId'));
    const lineIds = new Set(lines.map(line => text(line, 'id')));
    const counted = new Set(consumers
      .filter(c => lineIds.has(text(c, 'lineId')) && (BigInt(text(c, 'weight')) > 0n || (c.exactMinor != null && BigInt(text(c, 'exactMinor')) > 0n)))
      .map(c => text(c, 'participantId')));
    return {
      id: text(expense, 'id'), kind: 'expense',
      merchant: text(expense, 'merchant'), occurredAt: text(expense, 'occurredAt'), timeZone: text(expense, 'timeZone'),
      currency: text(expense, 'currency'),
      totalMinor: lines.reduce((sum, line) => sum + BigInt(text(line, 'amountMinor')), 0n),
      payerNames: payments.filter(p => name.has(text(p, 'participantId'))).map(p => name.get(text(p, 'participantId'))!).join(', '),
      consumerCount: counted.size,
      placeName: optional(place, 'name'), placeBranch: optional(place, 'branch'), placeAddress: optional(place, 'address'),
      planTitle: expense.planId == null ? null : plans.get(text(expense, 'planId')) ?? null,
    };
  });
  for (const transfer of facts.transfers) {
    const from = name.get(text(transfer, 'fromParticipantId'));
    const to = name.get(text(transfer, 'toParticipantId'));
    if (from === undefined || to === undefined) continue;
    rows.push({
      id: text(transfer, 'id'), kind: 'transfer',
      merchant: `${from} → ${to}`, occurredAt: text(transfer, 'occurredAt'), timeZone: null, currency: text(transfer, 'currency'),
      totalMinor: BigInt(text(transfer, 'amountMinor')), payerNames: from, consumerCount: 0,
      placeName: null, placeBranch: null, placeAddress: null, planTitle: null,
      version: transfer.version == null ? undefined : String(transfer.version),
    });
  }
  return rows.sort((a, b) => (a.occurredAt < b.occurredAt ? 1 : a.occurredAt > b.occurredAt ? -1 : 0));
}

export interface Settlement {
  currency: string;
  rows: { participantId: string; participantName: string; netMinor: bigint }[];
  missingRates: string[];
  transfers: { from: string; to: string; minor: bigint }[];
}

export function settlement(facts: LedgerFacts): Settlement {
  const target = text(facts.ledger, 'settlementCurrency');
  const rates = new Map(facts.exchangeRates.map(row => [text(row, 'currency'), text(row, 'rate')]));
  rates.set(target, '1');
  const name = names(facts);
  const missing = new Set<string>();
  const rows = new Map<string, { participantId: string; participantName: string; netMinor: bigint }>();
  for (const balance of computeBalances(
    facts.expenses.map(e => ({ expense: e.expense, expenseLine: e.lines, lineConsumer: e.consumers, expensePayment: e.payments })),
    facts.transfers,
  )) {
    if (!name.has(balance.participantId)) continue;
    const row = rows.get(balance.participantId) ?? { participantId: balance.participantId, participantName: name.get(balance.participantId)!, netMinor: 0n };
    const rate = rates.get(balance.currency);
    if (rate !== undefined) row.netMinor += convertMinor(balance.netMinor, balance.currency, target, rate);
    else if (balance.netMinor !== 0n) missing.add(balance.currency);
    rows.set(balance.participantId, row);
  }
  const sorted = [...rows.values()].sort((a, b) => compareSwiftStrings(a.participantName, b.participantName));
  return { currency: target, rows: sorted, missingRates: [...missing].sort(), transfers: plan(sorted) };
}

function plan(rows: Settlement['rows']): Settlement['transfers'] {
  const debtors = rows.filter(r => r.netMinor < 0n).map(r => ({ id: r.participantId, amount: -r.netMinor }));
  const creditors = rows.filter(r => r.netMinor > 0n).map(r => ({ id: r.participantId, amount: r.netMinor }));
  const order = (a: { id: string; amount: bigint }, b: { id: string; amount: bigint }) =>
    a.amount !== b.amount ? (a.amount > b.amount ? -1 : 1) : a.id > b.id ? -1 : a.id < b.id ? 1 : 0;
  const transfers: Settlement['transfers'] = [];
  while (debtors.length && creditors.length) {
    debtors.sort(order);
    creditors.sort(order);
    const amount = debtors[0].amount < creditors[0].amount ? debtors[0].amount : creditors[0].amount;
    transfers.push({ from: debtors[0].id, to: creditors[0].id, minor: amount });
    debtors[0].amount -= amount;
    creditors[0].amount -= amount;
    if (debtors[0].amount === 0n) debtors.shift();
    if (creditors[0].amount === 0n) creditors.shift();
  }
  return transfers;
}

export function categories(facts: LedgerFacts): string[] {
  const counts = new Map<string, number>();
  for (const { expense } of facts.expenses) {
    const value = ((expense.category as string | null) ?? '').replace(/^ +| +$/g, '');
    if (value) counts.set(value, (counts.get(value) ?? 0) + 1);
  }
  return [...counts].sort((a, b) => b[1] - a[1] || compareSwiftStrings(a[0], b[0])).map(([value]) => value);
}

export function lodging(facts: LedgerFacts): { name: string; branch: string | null; startAt: string; endAt: string }[] {
  const byPlace = new Map<string, { name: string; branch: string | null; startAt: string; endAt: string }>();
  const places = new Map(facts.places.map(row => [text(row, 'id'), row]));
  for (const { expense } of facts.expenses) {
    if (expense.category !== 'lodging' || expense.placeId == null) continue;
    const place = places.get(text(expense, 'placeId'));
    if (!place) continue;
    const at = text(expense, 'occurredAt');
    const entry = byPlace.get(text(place, 'id'));
    if (!entry) byPlace.set(text(place, 'id'), { name: text(place, 'name'), branch: optional(place, 'branch'), startAt: at, endAt: at });
    else {
      if (at < entry.startAt) entry.startAt = at;
      if (at > entry.endAt) entry.endAt = at;
    }
  }
  return [...byPlace.values()].sort((a, b) => (a.startAt < b.startAt ? -1 : a.startAt > b.startAt ? 1 : 0));
}
