import { sha256 } from '@noble/hashes/sha2.js';
import { formatDecimal, formatISO8601, formatLocalDate, isDateOnly, parseStoredDate } from '../format.ts';
import { expenseJournal } from '../journal.ts';
import { CATEGORY_IDS } from '../ledger/context.ts';
import { tripZone } from '../ledger/trip.ts';
import type { Env, ExpenseRows, LedgerFacts, LedgerReader, Row } from '../ports.ts';
import { inputObject, invalid, ReadToolError, readResult, resultText, utf8 } from './support/readResult.ts';
import type { SceneTool } from './support/sceneTool.ts';

type Money = { amount: string; currency: string };
type Measure = { kind: 'expense_total' } | { kind: 'paid' | 'borne' | 'out_of_pocket'; participant_id: string };
type Filter = { from_date?: string; before_date?: string; category_ids?: string[]; uncategorized?: true; payer_ids?: string[]; merchant?: string; unreimbursed_for?: string };
type Query = { view: 'list' | 'summary'; filter: Filter; measure: Measure; group_by?: 'day' | 'category'; limit: number; cursor?: string };
export type View = {
  facts: LedgerFacts;
  expenses: ExpenseRows[];
  timeZone: string;
  snapshot: string;
  participants: Map<string, Row>;
  places: Map<string, Row>;
  plans: Map<string, Row>;
  // expenseId → participantId → reimbursed minor units, before clamping to the share.
  reimbursed: Map<string, Map<string, bigint>>;
};
type Context = { reader: LedgerReader; env: Env; conversationId: string; ledgerId: string | null; signal?: AbortSignal; profile?: (phase: string, milliseconds: number) => void; sha256?: (text: string) => string };

const value = (row: Row, key: string): string => String(row[key]);
const optional = (row: Row, key: string): string | null => row[key] == null ? null : String(row[key]);
const compare = (a: string, b: string) => a < b ? -1 : a > b ? 1 : 0;
const compareId = (a: string, b: string) => a.length - b.length || compare(a, b);
const byId = (a: Row, b: Row) => compareId(value(a, 'id'), value(b, 'id'));
const alive = (rows: Row[]) => new Map(rows.filter(row => row.deletedAt == null).map(row => [value(row, 'id'), row]));
const money = (minor: bigint, currency: string): Money => ({ amount: formatDecimal(minor, currency), currency });
const fold = (s: string) => s.normalize('NFC').toLowerCase();
const category = (row: Row) => optional(row, 'category') || null;
const total = (row: ExpenseRows) => row.lines.reduce((sum, line) => sum + BigInt(value(line, 'amountMinor')), 0n);

/** The YYYY-MM-DD of an expense recorded without a time (local midnight in its stored zone), else null. */
export function dateOnlyDay(e: Row, at: number): string | null {
  const zone = optional(e, 'timeZone');
  return zone != null && isDateOnly(at, zone) ? formatLocalDate(at, zone) : null;
}

function id(input: unknown, field: string): string {
  if (typeof input !== 'string' || !/^[1-9][0-9]{0,18}$/.test(input) || BigInt(input) > 9223372036854775807n) invalid(`${field} must be a participant or expense ID copied from the context.`);
  return input;
}

function date(input: unknown, field: string): string | undefined {
  if (input === undefined) return undefined;
  if (typeof input !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(input) || input < '0001-01-01') invalid(`${field} must be YYYY-MM-DD.`);
  const parsed = Date.parse(`${input}T00:00:00Z`);
  if (!Number.isFinite(parsed) || new Date(parsed).toISOString().slice(0, 10) !== input) invalid(`${field} is not a valid date.`);
  return input;
}

function list(input: unknown, field: string, decode: (v: unknown) => string): string[] | undefined {
  if (input === undefined) return undefined;
  if (!Array.isArray(input) || input.length === 0 || input.length > 50) invalid(`${field} must contain 1 to 50 entries.`);
  return [...new Set(input.map(decode))].sort(compare);
}

function parseQuery(args: unknown): Query {
  const input = inputObject(args, ['view', 'filter', 'measure', 'group_by', 'limit', 'cursor']);
  if (input.view !== 'list' && input.view !== 'summary') invalid('view must be list or summary.');
  const raw = input.filter === undefined ? {} : inputObject(input.filter, ['from_date', 'before_date', 'category_ids', 'uncategorized', 'payer_ids', 'merchant', 'unreimbursed_for']);
  const filter: Filter = {};
  const from = date(raw.from_date, 'from_date'), before = date(raw.before_date, 'before_date');
  if (from && before && from >= before) invalid('from_date must precede before_date (exclusive).');
  if (from) filter.from_date = from;
  if (before) filter.before_date = before;
  const categories = list(raw.category_ids, 'category_ids', v => {
    if (typeof v !== 'string' || !CATEGORY_IDS.includes(v)) invalid('Unknown category ID.');
    return v;
  });
  if (categories) filter.category_ids = categories;
  if (raw.uncategorized !== undefined && typeof raw.uncategorized !== 'boolean') invalid('uncategorized must be a boolean.');
  if (raw.uncategorized) {
    if (categories) invalid('uncategorized and category_ids cannot be combined.');
    filter.uncategorized = true;
  }
  const payers = list(raw.payer_ids, 'payer_ids', v => id(v, 'payer_ids'));
  if (payers) filter.payer_ids = payers;
  if (raw.merchant !== undefined) {
    if (typeof raw.merchant !== 'string' || raw.merchant.length > 200) invalid('merchant must be a string of at most 200 characters.');
    const merchant = fold(raw.merchant.trim());
    if (merchant) filter.merchant = merchant;
  }
  if (raw.unreimbursed_for !== undefined) filter.unreimbursed_for = id(raw.unreimbursed_for, 'unreimbursed_for');
  const rawMeasure = input.measure === undefined ? { kind: 'expense_total' } : inputObject(input.measure, ['kind', 'participant_id']);
  let measure: Measure;
  if (rawMeasure.kind === 'expense_total') {
    if (rawMeasure.participant_id !== undefined) invalid('expense_total does not accept participant_id.');
    measure = { kind: 'expense_total' };
  } else if (rawMeasure.kind === 'paid' || rawMeasure.kind === 'borne' || rawMeasure.kind === 'out_of_pocket') {
    measure = { kind: rawMeasure.kind, participant_id: id(rawMeasure.participant_id, 'participant_id') };
  } else invalid('measure.kind must be expense_total, paid, borne or out_of_pocket.');
  if (input.view === 'summary') {
    if (input.limit !== undefined || input.cursor !== undefined) invalid('summary does not accept limit or cursor.');
    if (input.group_by !== undefined && input.group_by !== 'day' && input.group_by !== 'category') invalid('group_by must be day or category.');
  } else if (input.group_by !== undefined) invalid('group_by is only available in summary.');
  const limit = input.limit === undefined ? 20 : input.limit;
  if (typeof limit !== 'number' || !Number.isInteger(limit) || limit < 1 || limit > 50) invalid('limit must be an integer from 1 to 50.');
  if (input.cursor !== undefined && (typeof input.cursor !== 'string' || !input.cursor || input.cursor.length > 4096)) invalid('Invalid cursor length.');
  return { view: input.view, filter, measure, group_by: input.group_by as Query['group_by'], limit, cursor: input.cursor as string | undefined };
}

function cooperate(signal?: AbortSignal) {
  let nextYield = 0;
  return async () => {
    if (signal?.aborted) throw new Error('Aborted');
    // Check every batch, but only schedule a host timer after an 8 ms slice.
    // Scheduling for every small batch adds a full timer tick per 128 rows on Node.
    if (typeof setTimeout !== 'undefined' && Date.now() >= nextYield) {
      await new Promise<void>(resolve => setTimeout(resolve, 0));
      nextYield = Date.now() + 8;
    }
    if (signal?.aborted) throw new Error('Aborted');
  };
}

function sortedLines(row: ExpenseRows): Row[] {
  return [...row.lines].sort((a, b) => {
    const x = BigInt(String(a.sortOrder ?? 0)), y = BigInt(String(b.sortOrder ?? 0));
    return x < y ? -1 : x > y ? 1 : byId(a, b);
  });
}

function consumers(row: ExpenseRows): Row[] {
  const lineIds = new Set(row.lines.map(line => value(line, 'id')));
  return row.consumers.filter(c => lineIds.has(value(c, 'lineId')));
}

/** Hash query-visible data, not platform-specific DB rows, and never calculate every bill's split here. */
async function snapshot(view: Omit<View, 'snapshot'>, signal?: AbortSignal, nativeDigest?: (text: string) => string): Promise<string> {
  const hex = (bytes: Uint8Array) => Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');
  const digest = nativeDigest ?? ((text: string) => hex(sha256(utf8(text))));
  const hash = sha256.create();
  const pause = cooperate(signal);
  // Hash bounded canonical batches. Native SHA-256 avoids interpreting its compression loop in iOS JSC.
  // Both hosts use these exact batch boundaries and the same SHA-256 tree, so snapshots stay portable.
  let parts: string[] = [];
  const add = (v: unknown) => { parts.push(JSON.stringify(v)); };
  const flush = () => {
    if (parts.length) hash.update(utf8(digest(parts.join('\n') + '\n')));
    parts = [];
  };
  const participantIds = new Set<string>(), placeIds = new Set<string>(), planIds = new Set<string>();
  add(['expenses-v2', value(view.facts.ledger, 'id'), view.timeZone]);
  for (const [index, row] of view.expenses.entries()) {
    if (index % 128 === 0) { flush(); await pause(); }
    const e = row.expense;
    const occurred = parseStoredDate(value(e, 'occurredAt'));
    const end = e.endsAt == null ? null : parseStoredDate(value(e, 'endsAt'));
    if (!Number.isFinite(occurred) || (end !== null && !Number.isFinite(end))) throw new Error('Invalid stored expense date');
    add([value(e, 'id'), value(e, 'merchant'), category(e), occurred, end, optional(e, 'timeZone'), value(e, 'currency'),
      optional(e, 'note'), optional(e, 'originalMinor'), optional(e, 'originalCurrency'), optional(e, 'placeId'), optional(e, 'planId')]);
    add(sortedLines(row).map(l => [value(l, 'id'), value(l, 'kind'), optional(l, 'name'), String(l.quantity ?? 1),
      optional(l, 'unitMinor'), value(l, 'amountMinor'), value(l, 'splitRule'), String(l.sortOrder ?? 0)]));
    add(consumers(row).map(c => {
      participantIds.add(value(c, 'participantId'));
      return [value(c, 'lineId'), value(c, 'participantId'), String(c.weight ?? 1), optional(c, 'exactMinor')];
    }).sort((a, b) => compareId(a[0]!, b[0]!) || compareId(a[1]!, b[1]!)));
    add(row.payments.map(p => {
      participantIds.add(value(p, 'participantId'));
      return [value(p, 'participantId'), value(p, 'amountMinor')];
    }).sort((a, b) => compareId(a[0], b[0])));
    if (e.placeId != null) placeIds.add(value(e, 'placeId'));
    if (e.planId != null) planIds.add(value(e, 'planId'));
  }
  add([...participantIds].sort(compareId).map(id => [id, view.participants.get(id)?.name ?? null]));
  add([...placeIds].sort(compareId).map(id => {
    const row = view.places.get(id);
    return [id, ...['name', 'branch', 'address'].map(key => row ? optional(row, key) : null)];
  }));
  add([...planIds].sort(compareId).map(id => [id, view.plans.get(id)?.title ?? null]));
  // Appended only when present so snapshots of ledgers without reimbursements stay as they were.
  if (view.reimbursed.size) {
    add([...view.reimbursed].sort(([a], [b]) => compareId(a, b))
      .map(([expenseId, people]) => [expenseId, [...people].sort(([a], [b]) => compareId(a, b)).map(([id, minor]) => [id, String(minor)])]));
  }
  flush();
  return hex(hash.digest());
}

export async function load(context: Context, withSnapshot = true): Promise<View> {
  const conversation = await context.reader.conversation(context.conversationId);
  if (!context.ledgerId || conversation?.scope !== 'ledger' || conversation.ledgerId !== context.ledgerId) {
    throw new ReadToolError('ledger_unavailable', 'Open a ledger to query its expenses.');
  }
  const readStarted = Date.now();
  const facts = await context.reader.ledgerFacts(context.ledgerId);
  context.profile?.('read_facts', Date.now() - readStarted);
  if (!facts || facts.ledger.deletedAt != null || facts.ledger.id !== context.ledgerId) {
    throw new ReadToolError('ledger_unavailable', 'The current ledger is unavailable.');
  }
  const timeZone = tripZone(facts.ledger, context.env.timeZone);
  const view = {
    facts, timeZone,
    expenses: facts.expenses.filter(row => row.expense.deletedAt == null).sort((a, b) => byId(a.expense, b.expense)),
    participants: alive(facts.participants), places: alive(facts.places), plans: alive(facts.plans),
    reimbursed: reimbursedByExpense(facts.reimbursements ?? []),
  };
  if (!withSnapshot) return { ...view, snapshot: '' };
  const started = Date.now();
  const fingerprint = await snapshot(view, context.signal, context.sha256);
  context.profile?.('snapshot', Date.now() - started);
  return { ...view, snapshot: fingerprint };
}

function reimbursedByExpense(rows: Row[]): Map<string, Map<string, bigint>> {
  const result = new Map<string, Map<string, bigint>>();
  for (const row of rows) {
    if (row.deletedAt != null) continue;
    const people = result.get(value(row, 'expenseId')) ?? new Map<string, bigint>();
    people.set(value(row, 'participantId'), BigInt(value(row, 'amountMinor')));
    result.set(value(row, 'expenseId'), people);
  }
  return result;
}

function borne(row: ExpenseRows, participantId: string): bigint {
  return journal(row).filter(e => e.lineId != null && e.participantId === participantId).reduce((sum, e) => sum - e.amountMinor, 0n);
}

function reimbursedPart(view: View, row: ExpenseRows, participantId: string, share: bigint): bigint {
  const marked = view.reimbursed.get(value(row.expense, 'id'))?.get(participantId) ?? 0n;
  return share <= 0n ? 0n : marked < share ? marked : share;
}

function verifyMembers(view: View, query: Query) {
  const ids = [...(query.filter.payer_ids ?? []), ...(query.filter.unreimbursed_for ? [query.filter.unreimbursed_for] : []),
    ...(query.measure.kind === 'expense_total' ? [] : [query.measure.participant_id])];
  for (const id of ids) {
    if (!view.participants.has(id)) throw new ReadToolError('invalid_member', 'Use a participant ID from the current ledger.');
  }
}

function journal(row: ExpenseRows) {
  return expenseJournal({ expense: row.expense, expenseLine: row.lines, lineConsumer: consumers(row), expensePayment: row.payments });
}

function measured(view: View, row: ExpenseRows, measure: Measure): bigint | null {
  if (measure.kind === 'expense_total') return total(row);
  if (measure.kind === 'paid') {
    const payments = row.payments.filter(p => p.participantId === measure.participant_id);
    return payments.length ? payments.reduce((sum, p) => sum + BigInt(value(p, 'amountMinor')), 0n) : null;
  }
  if (!consumers(row).some(c => c.participantId === measure.participant_id)) return null;
  const share = borne(row, measure.participant_id);
  return measure.kind === 'borne' ? share : share - reimbursedPart(view, row, measure.participant_id, share);
}

const addMoney = (totals: Map<string, bigint>, currency: string, minor: bigint) => totals.set(currency, (totals.get(currency) ?? 0n) + minor);
const moneyList = (totals: Map<string, bigint>) => [...totals].sort(([a], [b]) => compare(a, b)).map(([currency, minor]) => money(minor, currency));

export async function queryExpenses(args: unknown, context: Context) {
  const query = parseQuery(args);
  const view = await load(context);
  verifyMembers(view, query);
  const key = JSON.stringify([context.ledgerId, query.filter, query.measure]);
  let after: string | undefined;
  if (query.cursor !== undefined) {
    let cursor: unknown;
    try { cursor = JSON.parse(query.cursor); } catch { throw new ReadToolError('invalid_cursor', 'Copy next_cursor unchanged.'); }
    if (!Array.isArray(cursor) || cursor.length !== 3 || cursor[0] !== key || typeof cursor[2] !== 'string') {
      throw new ReadToolError('invalid_cursor', 'Use the same ledger, filter and measure as the preceding page.');
    }
    if (cursor[1] !== view.snapshot) throw new ReadToolError('data_changed', 'The ledger changed. Restart the query without a cursor.');
    after = cursor[2];
  }
  const scanStarted = Date.now();
  const dates = localDay(view.timeZone);
  const matches: { row: ExpenseRows; at: number; day: string; dateOnly: string | null; minor: bigint }[] = [];
  const totals = new Map<string, bigint>();
  const groups = new Map<string | null, { count: number; totals: Map<string, bigint> }>();
  const filter = query.filter;
  const pause = cooperate(context.signal);
  const needsDay = query.view === 'list' || query.group_by === 'day' || filter.from_date !== undefined || filter.before_date !== undefined;
  for (const [index, row] of view.expenses.entries()) {
    if (index % 128 === 0) await pause();
    const e = row.expense;
    if (filter.category_ids && !filter.category_ids.includes(category(e) ?? '')) continue;
    if (filter.uncategorized && category(e) !== null) continue;
    if (filter.merchant && !fold(value(e, 'merchant')).includes(filter.merchant)) continue;
    if (filter.payer_ids && !row.payments.some(p => filter.payer_ids!.includes(value(p, 'participantId')))) continue;
    if (filter.unreimbursed_for) {
      const share = consumers(row).some(c => c.participantId === filter.unreimbursed_for) ? borne(row, filter.unreimbursed_for) : 0n;
      if (share <= 0n || reimbursedPart(view, row, filter.unreimbursed_for, share) > 0n) continue;
    }
    const at = parseStoredDate(value(e, 'occurredAt'));
    const dateOnly = dateOnlyDay(e, at);
    const day = dateOnly ?? (needsDay ? dates(at) : '');
    if ((filter.from_date && day < filter.from_date) || (filter.before_date && day >= filter.before_date)) continue;
    const minor = measured(view, row, query.measure);
    if (minor === null) continue;
    matches.push({ row, at, day, dateOnly, minor });
    if (query.view === 'summary') {
      addMoney(totals, value(e, 'currency'), minor);
      if (query.group_by) {
        const groupKey = query.group_by === 'day' ? day : category(e);
        const group = groups.get(groupKey) ?? { count: 0, totals: new Map<string, bigint>() };
        group.count++;
        addMoney(group.totals, value(e, 'currency'), minor);
        groups.set(groupKey, group);
        if (groups.size > 100) throw new ReadToolError('result_too_large', 'More than 100 groups. Narrow the date range.');
      }
    }
  }
  context.profile?.('scan_and_aggregate', Date.now() - scanStarted);
  const common = { snapshot: view.snapshot, time_zone: view.timeZone, filter: query.filter, measure: query.measure, matched_count: matches.length };
  if (query.view === 'summary') {
    return { ...common, totals_by_currency: moneyList(totals), ...(query.group_by ? { groups: [...groups]
      .sort(([a], [b]) => a === null ? 1 : b === null ? -1 : compare(a, b))
      .map(([key, group]) => ({ key, matched_count: group.count, totals_by_currency: moneyList(group.totals) })) } : {}) };
  }
  matches.sort((a, b) => b.at - a.at || compareId(value(b.row.expense, 'id'), value(a.row.expense, 'id')));
  const position = after === undefined ? -1 : matches.findIndex(m => m.row.expense.id === after);
  if (after !== undefined && position < 0) throw new ReadToolError('invalid_cursor', 'The cursor is not part of this query. Restart without it.');
  let end = Math.min(position + 1 + query.limit, matches.length);
  for (;;) {
    const expenses = matches.slice(position + 1, end).map(({ row, at, day, dateOnly, minor }) => ({
      id: value(row.expense, 'id'), version: optional(row.expense, 'version'), occurred_at: dateOnly ?? formatISO8601(at, view.timeZone), local_date: day,
      merchant: value(row.expense, 'merchant'), category_id: category(row.expense),
      total: money(total(row), value(row.expense, 'currency')), measured: money(minor, value(row.expense, 'currency')),
    }));
    const result = { ...common, expenses, next_cursor: end < matches.length ? JSON.stringify([key, view.snapshot, expenses.at(-1)?.id]) : null };
    try { resultText(result); return result; }
    catch (error) {
      if (!(error instanceof ReadToolError) || error.code !== 'result_too_large' || expenses.length <= 1) throw error;
      end--;
    }
  }
}

/** YYYY-MM-DD of a moment in the ledger time zone. */
export function localDay(timeZone: string): (ms: number) => string {
  const formatter = new Intl.DateTimeFormat('en-US', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' });
  return ms => {
    const p = Object.fromEntries(formatter.formatToParts(new Date(ms)).map(p => [p.type, p.value]));
    return `${p.year.padStart(4, '0')}-${p.month}-${p.day}`;
  };
}

export async function getExpense(args: unknown, context: Context) {
  const input = inputObject(args, ['expense_id', 'expected_snapshot']);
  const expenseId = id(input.expense_id, 'expense_id');
  if (input.expected_snapshot !== undefined && (typeof input.expected_snapshot !== 'string' || !/^[a-f0-9]{64}$/.test(input.expected_snapshot))) invalid('expected_snapshot must be copied from query_expenses.');
  const view = await load(context);
  const row = view.expenses.find(row => row.expense.id === expenseId);
  if (!row) throw new ReadToolError('expense_not_found', 'This expense is not available in the current ledger.');
  if (input.expected_snapshot !== undefined && input.expected_snapshot !== view.snapshot) throw new ReadToolError('data_changed', 'The ledger changed. Query it again before reading this detail.');
  return { snapshot: view.snapshot, time_zone: view.timeZone, expense: expenseDetail(view, row) };
}

/** One expense with its payments, shares, lines, place and plan. */
export function expenseDetail(view: View, row: ExpenseRows) {
  const e = row.expense, currency = value(e, 'currency'), expenseId = value(e, 'id');
  const participant = (id: string) => ({ id, name: view.participants.get(id)?.name as string | undefined ?? null });
  const amounts = (values: Map<string, bigint>) => [...values].sort(([a], [b]) => compareId(a, b))
    .map(([id, minor]) => ({ participant: participant(id), money: money(minor, currency) }));
  const withReimbursed = (values: Map<string, bigint>) => amounts(values).map(entry => {
    const reimbursed = reimbursedPart(view, row, entry.participant.id, values.get(entry.participant.id) ?? 0n);
    return { ...entry, ...(reimbursed > 0n ? { reimbursed: money(reimbursed, currency) } : {}) } as typeof entry & { reimbursed?: Money };
  });
  const payments = new Map<string, bigint>(), shares = new Map<string, bigint>();
  const lineShares = new Map<string, Map<string, bigint>>();
  for (const p of row.payments) addMoney(payments, value(p, 'participantId'), BigInt(value(p, 'amountMinor')));
  const lineConsumers = consumers(row);
  for (const c of lineConsumers) shares.set(value(c, 'participantId'), 0n);
  for (const entry of journal(row)) {
    if (entry.lineId == null) continue;
    addMoney(shares, entry.participantId, -entry.amountMinor);
    const line = lineShares.get(entry.lineId) ?? new Map<string, bigint>();
    addMoney(line, entry.participantId, -entry.amountMinor);
    lineShares.set(entry.lineId, line);
  }
  const place = view.places.get(String(e.placeId)), plan = view.plans.get(String(e.planId));
  // A date-only moment reads as its date, so the model never states a time and copying it back keeps it date-only.
  const occurredAt = parseStoredDate(value(e, 'occurredAt')), endsAt = e.endsAt == null ? null : parseStoredDate(value(e, 'endsAt'));
  return {
      id: expenseId, version: optional(e, 'version'), merchant: value(e, 'merchant'), category_id: category(e),
      occurred_at: dateOnlyDay(e, occurredAt) ?? formatISO8601(occurredAt, view.timeZone),
      ends_at: endsAt == null ? null : dateOnlyDay(e, endsAt) ?? formatISO8601(endsAt, view.timeZone),
      note: optional(e, 'note'), total: money(total(row), currency),
      original: e.originalMinor != null && e.originalCurrency != null ? money(BigInt(value(e, 'originalMinor')), value(e, 'originalCurrency')) : null,
      payments: amounts(payments), shares: withReimbursed(shares),
      lines: sortedLines(row).map(l => ({
        id: value(l, 'id'), kind: value(l, 'kind'), name: optional(l, 'name'), quantity: String(l.quantity ?? 1),
        subtotal: money(BigInt(value(l, 'amountMinor')), currency), split_rule: value(l, 'splitRule'),
        consumers: lineConsumers.filter(c => c.lineId === l.id).sort((a, b) => compareId(value(a, 'participantId'), value(b, 'participantId'))).map(c => ({
          participant: participant(value(c, 'participantId')), weight: String(c.weight ?? 1),
          exact: c.exactMinor == null ? null : money(BigInt(value(c, 'exactMinor')), currency),
        })),
        shares: amounts(lineShares.get(value(l, 'id')) ?? new Map()),
        ...(l.refundedAt == null ? {} : { refunded_on: formatISO8601(parseStoredDate(value(l, 'refundedAt')), view.timeZone).slice(0, 10) }),
      })),
      place: place ? { id: value(place, 'id'), name: optional(place, 'name'), branch: optional(place, 'branch'), address: optional(place, 'address') } : null,
      plan: plan ? { id: value(plan, 'id'), title: optional(plan, 'title') } : null,
  };
}

const idSchema = { type: 'string', pattern: '^[1-9][0-9]{0,18}$' };
const idsSchema = { type: 'array', minItems: 1, maxItems: 50, items: idSchema };

export const queryExpensesTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'query_expenses',
    execution: 'either',
    label: 'Search expenses',
    description: 'Search recorded expenses in the current ledger, or summarize all matches by currency, day or category.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['view'],
      properties: {
        view: { type: 'string', enum: ['list', 'summary'] },
        filter: {
          type: 'object', additionalProperties: false,
          properties: {
            from_date: { type: 'string', description: 'Inclusive YYYY-MM-DD in the ledger time zone, based on when the expense occurred.' },
            before_date: { type: 'string', description: 'Exclusive YYYY-MM-DD in the ledger time zone.' },
            category_ids: { type: 'array', minItems: 1, maxItems: 50, items: { type: 'string', enum: CATEGORY_IDS } },
            uncategorized: { type: 'boolean', description: 'True selects only uncategorized expenses; cannot combine with category_ids.' },
            payer_ids: { ...idsSchema, description: 'Expenses with a payment by any of these participant IDs. Does not change the measured amount.' },
            merchant: { type: 'string', maxLength: 200, description: 'Case-insensitive merchant substring.' },
            unreimbursed_for: { ...idSchema, description: 'Only bills where this member bears a share that has not been marked reimbursed by a company or other third party.' },
          },
        },
        measure: {
          type: 'object', additionalProperties: false, required: ['kind'],
          properties: {
            kind: { type: 'string', enum: ['expense_total', 'paid', 'borne', 'out_of_pocket'], description: 'Default expense_total. paid sums actual payments; borne sums final shares, including zero shares; out_of_pocket is borne minus what a company or other third party reimbursed.' },
            participant_id: { ...idSchema, description: 'Member ID for paid, borne or out_of_pocket; omit for expense_total.' },
          },
        },
        group_by: { type: 'string', enum: ['day', 'category'], description: 'Only for summary. Totals always keep currencies separate.' },
        limit: { type: 'integer', minimum: 1, maximum: 50, description: 'Only for list; default 20.' },
        cursor: { type: 'string', maxLength: 4096, description: 'Only for list; copy next_cursor and repeat the same filter/measure.' },
      },
    },
    instructions: `For history and statistics beyond the recent 20 activities; repayments and pending cards are not included. Summary covers all matches. Dates are when the expense occurred, in the ledger time zone, not stay dates.
Copy participant IDs from <participant_refs> or results. Tell bill totals, payments, borne shares and out-of-pocket spending after reimbursement apart; ask when a personal-spending request is ambiguous. Keep currencies separate. On data_changed, query again without a cursor.`,
  },
  run: (args, context) => readResult(() => queryExpenses(args, context)),
};

export const getExpenseTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'get_expense',
    execution: 'either',
    label: 'Read expense details',
    description: 'Read an expense’s items, payments and calculated shares.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['expense_id'],
      properties: {
        expense_id: { ...idSchema, description: 'Copy the expense ID from the recent expense context or query_expenses.' },
        expected_snapshot: { type: 'string', description: 'When following up on query_expenses, copy its snapshot to detect changed data.' },
      },
    },
    instructions: 'To explain a bill or split. Find an uncertain bill with query_expenses first and pass its snapshot; query again on data_changed.',
  },
  run: (args, context) => readResult(() => getExpense(args, context)),
};
