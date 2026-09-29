export type Row = Record<string, unknown>;

export type JournalErrorKind = 'noLines' | 'noItemLine' | 'noConsumers' | 'exactSharesMismatch' | 'invalidRow';

export class JournalError extends Error {
  readonly kind: JournalErrorKind;
  readonly lineId?: string;

  constructor(kind: JournalErrorKind, lineId?: string) {
    super(kind);
    this.name = 'JournalError';
    this.kind = kind;
    this.lineId = lineId;
  }
}

export interface JournalEntry {
  participantId: string;
  currency: string;
  amountMinor: bigint;
  lineId?: string;
}

interface Line {
  id: string;
  kind: string;
  splitRule: string;
  amountMinor: bigint;
  sortOrder: bigint;
}

interface Consumer {
  lineId: string;
  participantId: string;
  weight: bigint;
  exactMinor: bigint | null;
}

interface Payment {
  participantId: string;
  amountMinor: bigint;
}

function str(row: Row, key: string): string {
  return row[key] as string;
}

function bigintOf(row: Row, key: string): bigint {
  return BigInt(row[key] as string);
}

function bigintOrNull(row: Row, key: string): bigint | null {
  const value = row[key];
  return value === null || value === undefined ? null : BigInt(value as string);
}

const LINE_KINDS = new Set(['item', 'tax', 'service', 'tip', 'discount', 'rounding']);
const SPLIT_RULES = new Set(['weighted', 'exact', 'proportional']);

function parseLine(row: Row): Line {
  const id = str(row, 'id');
  const kind = str(row, 'kind');
  const splitRule = str(row, 'splitRule');
  if (!LINE_KINDS.has(kind) || !SPLIT_RULES.has(splitRule)) throw new JournalError('invalidRow', id);
  return { id, kind, splitRule, amountMinor: bigintOf(row, 'amountMinor'), sortOrder: bigintOrNull(row, 'sortOrder') ?? 0n };
}

function parseConsumer(row: Row): Consumer {
  return { lineId: str(row, 'lineId'), participantId: str(row, 'participantId'), weight: bigintOrNull(row, 'weight') ?? 1n, exactMinor: bigintOrNull(row, 'exactMinor') };
}

function parsePayment(row: Row): Payment {
  return { participantId: str(row, 'participantId'), amountMinor: bigintOf(row, 'amountMinor') };
}

export function allocateAmount(amount: bigint, weights: Map<string, bigint>): Map<string, bigint> {
  const result = new Map<string, bigint>();
  for (const id of weights.keys()) result.set(id, 0n);

  const positive = [...weights].filter(([, weight]) => weight > 0n);
  const totalWeight = positive.reduce((sum, [, weight]) => sum + weight, 0n);
  if (totalWeight <= 0n) return result;

  const magnitude = amount < 0n ? -amount : amount;
  let remainder = magnitude;
  for (const [id, weight] of positive) {
    const share = (magnitude * weight) / totalWeight;
    result.set(id, share);
    remainder -= share;
  }

  for (const id of positive.map(([id]) => id).sort()) {
    if (remainder <= 0n) break;
    result.set(id, result.get(id)! + 1n);
    remainder -= 1n;
  }

  if (amount < 0n) for (const [id, value] of result) result.set(id, -value);
  return result;
}

interface LineAllocation {
  lineId: string;
  participantId: string;
  owedMinor: bigint;
}

function assertUniqueParticipants(consumers: Consumer[], lineId: string): void {
  const seen = new Set<string>();
  for (const consumer of consumers) {
    if (seen.has(consumer.participantId)) throw new JournalError('invalidRow', lineId);
    seen.add(consumer.participantId);
  }
}

function allocateLines(lines: Line[], consumers: Consumer[]): LineAllocation[] {
  if (lines.length === 0) throw new JournalError('noLines');
  if (!lines.some((line) => line.kind === 'item')) throw new JournalError('noItemLine');

  const consumersByLine = new Map<string, Consumer[]>();
  for (const consumer of consumers) {
    const bucket = consumersByLine.get(consumer.lineId);
    if (bucket) bucket.push(consumer);
    else consumersByLine.set(consumer.lineId, [consumer]);
  }

  const sortedLines = [...lines].sort((a, b) => (a.sortOrder < b.sortOrder ? -1 : a.sortOrder > b.sortOrder ? 1 : 0));
  const allocations: LineAllocation[] = [];
  const itemSubtotals = new Map<string, bigint>();

  for (const line of sortedLines) {
    if (line.splitRule === 'proportional') continue;
    const lineConsumers = consumersByLine.get(line.id) ?? [];
    assertUniqueParticipants(lineConsumers, line.id);
    let shares: Map<string, bigint>;
    switch (line.splitRule) {
      case 'weighted': {
        const weights = new Map(lineConsumers.map((c) => [c.participantId, c.weight]));
        if (![...weights.values()].some((w) => w > 0n)) throw new JournalError('noConsumers', line.id);
        shares = allocateAmount(line.amountMinor, weights);
        break;
      }
      case 'exact': {
        const exact = new Map(lineConsumers.map((c) => [c.participantId, c.exactMinor ?? 0n]));
        if (exact.size === 0) throw new JournalError('noConsumers', line.id);
        const total = [...exact.values()].reduce((sum, v) => sum + v, 0n);
        if (total !== line.amountMinor) throw new JournalError('exactSharesMismatch', line.id);
        shares = exact;
        break;
      }
      default:
        throw new JournalError('invalidRow', line.id);
    }
    for (const [participantId, owed] of shares) {
      allocations.push({ lineId: line.id, participantId, owedMinor: owed });
      if (line.kind === 'item') itemSubtotals.set(participantId, (itemSubtotals.get(participantId) ?? 0n) + owed);
    }
  }

  for (const line of sortedLines) {
    if (line.splitRule !== 'proportional') continue;
    const shares = allocateAmount(line.amountMinor, itemSubtotals);
    if (!(line.amountMinor === 0n || [...shares.values()].some((v) => v !== 0n))) throw new JournalError('noConsumers', line.id);
    for (const [participantId, owed] of shares) allocations.push({ lineId: line.id, participantId, owedMinor: owed });
  }

  return allocations;
}

export interface ExpensePayloadRows {
  expense: Row;
  expenseLine: Row[];
  lineConsumer: Row[];
  expensePayment: Row[];
}

export function expenseJournal(rows: ExpensePayloadRows): JournalEntry[] {
  const currency = str(rows.expense, 'currency');
  const allocations = allocateLines(rows.expenseLine.map(parseLine), rows.lineConsumer.map(parseConsumer));
  const payments = rows.expensePayment.map(parsePayment);

  const entries: JournalEntry[] = payments.map((payment) => ({ participantId: payment.participantId, currency, amountMinor: payment.amountMinor }));
  for (const allocation of allocations) {
    entries.push({ participantId: allocation.participantId, currency, amountMinor: -allocation.owedMinor, lineId: allocation.lineId });
  }
  return entries;
}

export function transferJournal(row: Row): JournalEntry[] {
  const currency = str(row, 'currency');
  const amount = bigintOf(row, 'amountMinor');
  return [
    { participantId: str(row, 'fromParticipantId'), currency, amountMinor: amount },
    { participantId: str(row, 'toParticipantId'), currency, amountMinor: -amount },
  ];
}

export interface Balance {
  participantId: string;
  currency: string;
  netMinor: bigint;
}

export function computeBalances(expenses: ExpensePayloadRows[], transfers: Row[]): Balance[] {
  const totals = new Map<string, Map<string, bigint>>();
  const add = (entry: JournalEntry) => {
    const byCurrency = totals.get(entry.participantId) ?? new Map<string, bigint>();
    byCurrency.set(entry.currency, (byCurrency.get(entry.currency) ?? 0n) + entry.amountMinor);
    totals.set(entry.participantId, byCurrency);
  };

  for (const rows of expenses) {
    if (rows.expense.deletedAt != null) continue;
    for (const entry of expenseJournal(rows)) add(entry);
  }
  for (const transfer of transfers) {
    if (transfer.deletedAt != null) continue;
    for (const entry of transferJournal(transfer)) add(entry);
  }

  const balances: Balance[] = [];
  for (const [participantId, byCurrency] of totals) {
    for (const [currency, netMinor] of byCurrency) balances.push({ participantId, currency, netMinor });
  }
  return balances;
}
