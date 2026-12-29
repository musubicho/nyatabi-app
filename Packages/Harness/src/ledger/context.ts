import { attr, element, esc } from '../context/tags.ts';
import { formatDecimal, formatExpenseWhen, formatMonthDayTime, parseStoredDate } from '../format.ts';
import type { Env, LedgerFacts, LedgerReader, Row } from '../ports.ts';
import { activity, categories, isGuest, liveParticipants, lodging, myParticipantId, settlement } from './facts.ts';
import { messageLines } from '../tools/support/reference.ts';
import { plansText, tripPhase } from './trip.ts';

export class ProposalError extends Error {}

const HOME_ONLY = ['subscriptions', 'rent', 'utilities'];
export const CATEGORY_IDS = ['food', 'drinks', 'convenience', 'alcohol', 'desserts', 'takeout', 'groceries', 'household', 'transit', 'flights', 'taxi', 'driving', 'lodging', 'tickets', 'activities', 'visa_insurance', 'shopping', 'souvenirs', 'entertainment', 'medical', 'telecom', 'subscriptions', 'rent', 'utilities', 'other'];

export interface LedgerSections {
  overview: string[];
  balances: string;
  lodging: string | null;
  expenses: string | null;
  plans: string | null;
}

const field = (tag: string, value: string) => `<${tag}>${esc(value)}</${tag}>`;

function overviewFields(facts: LedgerFacts, env: Env, reference: string | null): string[] {
  const { ledger } = facts;
  const participants = liveParticipants(facts);
  const me = myParticipantId(facts, env.actorId);
  const myName = participants.find(p => p.id === me)?.name as string | undefined;
  const presets = ledger.startsOn != null ? CATEGORY_IDS.filter(id => !HOME_ONLY.includes(id)) : CATEGORY_IDS;
  const used = categories(facts).filter(id => presets.includes(id));
  const target = settlement(facts).currency;
  const attrs = Object.entries({
    name: ledger.name, default_currency: ledger.defaultCurrency, settlement_currency: target,
    timezone: ledger.timeZone, start: ledger.startsOn, end: ledger.endsOn,
  }).filter(([, value]) => value != null).map(([key, value]) => ` ${key}="${attr(String(value))}"`).join('');
  const fields = [`<ledger${attrs}/>`];
  if (myName !== undefined) fields.push(field('current_user', myName));
  fields.push(field('members', participants.filter(p => !isGuest(p)).map(p => p.name).join(', ')));
  const guests = participants.filter(isGuest);
  if (guests.length) fields.push(field('guests', guests.map(p => p.name).join(', ')));
  fields.push(field('participant_refs', JSON.stringify(participants.map(p => ({ id: String(p.id), name: p.name, current_user: p.id === me })))));
  fields.push(field('exchange_rates', facts.exchangeRates.length
    ? facts.exchangeRates.map(r => `1 ${r.currency} = ${r.rate} ${target}`).join('; ') : 'none set'));
  fields.push(field('categories', [...used, ...presets.filter(id => !used.includes(id))].join(', ')));
  if (ledger.note != null) fields.push(field('description', ledger.note as string));
  if (reference) fields.push(reference);
  return fields;
}

export const renderOverview = (fields: string[]) => `<overview>\n${fields.join('\n')}\n</overview>`;

function balancesText(facts: LedgerFacts, env: Env): string {
  const summary = settlement(facts);
  const money = (minor: bigint) => formatDecimal(minor, summary.currency);
  const lines: string[] = [];
  if (summary.rows.every(row => row.netMinor === 0n)) lines.push('No one owes anything yet.');
  else {
    lines.push('Net balance per member (positive: others owe them; negative: they owe others):');
    for (const row of summary.rows) lines.push(esc(`- ${row.participantName}: ${money(row.netMinor)}`));
    const name = (id: string) => summary.rows.find(r => r.participantId === id)?.participantName ?? '';
    if (summary.transfers.length) {
      lines.push('Suggested settlement (fewest transfers):');
      for (const t of summary.transfers) lines.push(esc(`- ${name(t.from)} pays ${name(t.to)} ${money(t.minor)}`));
    }
  }
  if (summary.missingRates.length) lines.push(`Missing exchange rates for ${summary.missingRates.join(', ')}; those amounts are left out above.`);
  if (tripPhase(facts.ledger, env.now, env.timeZone)?.kind === 'before') {
    const rows = activity(facts);
    const totals = new Map<string, bigint>();
    for (const row of rows) totals.set(row.currency, (totals.get(row.currency) ?? 0n) + row.totalMinor);
    lines.push(rows.length
      ? `Recorded ${rows.length} expenses before the trip: ${[...totals].map(([currency, minor]) => `${formatDecimal(minor, currency)} ${currency}`).join(', ')}`
      : 'No expenses recorded yet.');
  }
  return element('balances', lines.join('\n'), { currency: summary.currency });
}

function lodgingText(facts: LedgerFacts, env: Env): string | null {
  const stays = lodging(facts);
  if (!stays.length) return null;
  const at = (value: string) => formatMonthDayTime(parseStoredDate(value), env.timeZone, env.timeZone);
  return element('lodging', stays.map(stay =>
    esc(`- ${[stay.name, stay.branch].filter(v => v != null).join(' ')}, ${at(stay.startAt)} – ${at(stay.endAt)}`)).join('\n'));
}

function expensesText(facts: LedgerFacts, env: Env): string | null {
  const rows = activity(facts).slice(0, 20);
  if (!rows.length) return null;
  return element('expenses', rows.map(row => {
    const when = formatExpenseWhen(parseStoredDate(row.occurredAt), row.timeZone, env.timeZone);
    let line = `- ${row.kind} ${row.id}${row.version == null ? '' : ` (version ${row.version})`}: ${when} ${row.merchant} ${formatDecimal(row.totalMinor, row.currency)} ${row.currency}, paid by ${row.payerNames}, split by ${row.consumerCount}`;
    if (row.planTitle != null) line += `, for ${row.planTitle}`;
    if (row.placeName != null) {
      line += `, at ${[row.placeName, row.placeBranch].filter(v => v != null).join(' ')}` + (row.placeAddress != null ? ` · ${row.placeAddress}` : '');
    }
    return esc(line);
  }).join('\n'), { note: 'Newest first, at most 20.' });
}

const EXCERPT_CHARS = 1500;
const EXCERPT_MESSAGES = 20;

export async function referenceConversation(reader: LedgerReader, conversationId: string): Promise<string | null> {
  const conversation = await reader.conversation(conversationId);
  const reference = conversation?.referenceConversationId as string | null | undefined;
  const until = conversation?.referenceUntil as string | null | undefined;
  if (reference == null || until == null) return null;
  const messages = await reader.referenceMessages(reference, until, null, EXCERPT_MESSAGES + 1);
  const { lines, complete } = messageLines(messages.slice(0, EXCERPT_MESSAGES), EXCERPT_CHARS, false);
  if (!lines.length) return null;
  const earlier = messages.length > EXCERPT_MESSAGES || !complete;
  const note = earlier
    ? 'Read-only. The latest part of the home-screen chat where this ledger was created; search_chat_history and read_chat_history with scope="origin" read the rest.'
    : 'Read-only. The home-screen chat where this ledger was created.';
  return `<reference_conversation id="${attr(reference)}" note="${attr(note)}">\n${esc(lines.join('\n'))}\n</reference_conversation>`;
}

const RECEIPT_FIELDS = ['<ledger', '<current_user>', '<members>', '<guests>', '<categories>'];

export async function receiptContext(reader: LedgerReader, env: Env, ledgerId: string): Promise<{ text: string; trip: boolean }> {
  const facts = await reader.ledgerFacts(ledgerId);
  if (!facts || facts.ledger.deletedAt != null) throw new ProposalError('ledgerUnavailable');
  if (facts.ledger.archivedAt != null) throw new ProposalError('ledgerReadOnly');
  const overview = overviewFields(facts, env, null).filter(field => RECEIPT_FIELDS.some(tag => field.startsWith(tag)));
  const sections = [renderOverview(overview), plansText(facts, env)].filter(section => section != null);
  return { text: `<context>\n${sections.join('\n')}\n</context>`, trip: facts.ledger.startsOn != null };
}

export async function ledgerSections(reader: LedgerReader, env: Env, ledgerId: string, conversationId: string): Promise<LedgerSections> {
  const facts = await reader.ledgerFacts(ledgerId);
  if (!facts || facts.ledger.deletedAt != null) throw new ProposalError('ledgerUnavailable');
  const plans = plansText(facts, env);
  return {
    overview: overviewFields(facts, env, await referenceConversation(reader, conversationId)),
    balances: balancesText(facts, env),
    lodging: plans == null ? lodgingText(facts, env) : null,
    expenses: expensesText(facts, env),
    plans,
  };
}

export async function homeText(reader: LedgerReader, env: Env): Promise<string> {
  const profile = await reader.profile();
  const lines = [profile ? field('current_user', profile.displayName) : '<current_user unknown="true"/>'];
  const ledgers = await reader.activeLedgers();
  if (!ledgers.length) lines.push('No active ledgers.');
  else {
    lines.push('Active ledgers:');
    for (const ledger of ledgers) {
      const facts = await reader.ledgerFacts(ledger.id as string);
      if (facts) lines.push(esc(ledgerSummary(facts, env)));
    }
  }
  return element('home', lines.join('\n'));
}

function dateRange(ledger: Row): string | null {
  const start = ledger.startsOn as string | null;
  const end = ledger.endsOn as string | null;
  if (start != null && end != null) return `${start} to ${end}`;
  if (start != null) return `from ${start}`;
  if (end != null) return `until ${end}`;
  return null;
}

function ledgerSummary(facts: LedgerFacts, env: Env): string {
  const ledger = facts.ledger;
  let line = `- ${ledger.name}`;
  const dates = dateRange(ledger);
  if (dates) line += ` (${dates})`;
  line += `: members ${liveParticipants(facts).map(p => p.name).join(', ')}; records ${ledger.defaultCurrency}, settles ${ledger.settlementCurrency}`;
  const me = myParticipantId(facts, env.actorId);
  const summary = settlement(facts);
  const net = summary.rows.find(row => row.participantId === me)?.netMinor;
  if (net !== undefined && net !== 0n) {
    line += `; the user ${net > 0n ? 'is owed' : 'owes'} ${formatDecimal(net < 0n ? -net : net, summary.currency)} ${summary.currency}`;
  }
  if (ledger.note != null) line += `; description: ${ledger.note}`;
  return line;
}

export const CARD_KIND: Record<string, string> = { proposal: 'expense', expenseChanges: 'expense changes', repayment: 'repayment', planProposal: 'plans', planChanges: 'plan changes', ledgerProposal: 'new ledger', booking: 'booking', expenseBackfill: 'backfill', settingsChange: 'settings', actionProposal: 'action', importProposal: 'import', feedback: 'feedback report', uiCard: 'card', operationDone: 'done', operationProposal: 'operation' };

export function cardSummary(kind: string, payload: string | null): string | null {
  let value: Record<string, unknown>;
  try { value = JSON.parse(payload ?? ''); } catch { return null; }
  const text = (key: string) => (typeof value[key] === 'string' ? value[key] as string : '');
  switch (kind) {
    case 'proposal': return `${text('merchant')} ${text('amount')} ${text('currency')}`.trim() + (text('plan') ? ` → ${text('plan')}` : '');
    case 'repayment': return `${text('from')} → ${text('to')} ${text('amount')} ${text('currency')}`.trim();
    case 'planProposal': return Array.isArray(value.plans) ? value.plans.map(plan => (plan as { title?: unknown }).title).filter(t => typeof t === 'string').join(', ') : null;
    case 'planChanges': return Array.isArray(value.changes)
      ? value.changes.map(change => `${(change as { plan?: unknown }).plan} ${(change as { action?: unknown }).action}`).join(', ') : null;
    case 'booking': {
      const booking = value.booking as { title?: unknown } | undefined;
      const payment = value.payment as { amount?: unknown; currency?: unknown } | undefined;
      const name = text('plan') || (typeof booking?.title === 'string' ? booking.title : '');
      return `${name} booked` + (payment ? `, paid ${payment.amount} ${payment.currency}` : '');
    }
    case 'ledgerProposal': return [text('name'), text('startsOn') && text('endsOn') ? `${text('startsOn')} to ${text('endsOn')}` : ''].filter(Boolean).join(', ');
    case 'expenseChanges': return expenseChangesSummary(value);
    case 'expenseBackfill': return backfillSummary(value);
    case 'feedback': return text('title') || null;
    case 'settingsChange': return Array.isArray(value.changes)
      ? value.changes.map(change => `${(change as { id?: unknown }).id}=${(change as { value?: unknown }).value}`).join(', ') : null;
    case 'actionProposal': return [text('action'), text('date'), text('ledger') && `→ ${text('ledger')}`].filter(Boolean).join(' ') || null;
    case 'uiCard': return uiCardSummary(value);
    case 'operationDone': return [`${text('id')}: ${text('summary')}`, text('undoFailed') && `undo failed: ${text('undoFailed')}`].filter(Boolean).join('; ');
    case 'operationProposal': {
      const done = value.done as { summary?: unknown } | undefined;
      return [`${text('id')} ${JSON.stringify(value.args ?? {})}`, typeof done?.summary === 'string' ? `ran: ${done.summary}` : ''].filter(Boolean).join('; ');
    }
    case 'importProposal': {
      const count = (key: string) => (Array.isArray(value[key]) ? (value[key] as unknown[]).length : 0);
      const into = value.new_ledger && typeof value.new_ledger === 'object' ? `new ledger ${(value.new_ledger as { name?: unknown }).name}` : text('ledger') || 'this ledger';
      return `${count('expenses')} expenses, ${count('plans')} plans, ${count('unrecognized')} rows skipped → ${into}`;
    }
    default: return null;
  }
}

// A show_card card: its title, the bound settings the user changed on it (what the model must not assume still holds), and what
// they submitted.
function uiCardSummary(value: Record<string, unknown>): string | null {
  const head = value.head as { title?: unknown } | undefined;
  const changes = Array.isArray(value.changes) ? value.changes as { id?: unknown; from?: unknown; to?: unknown }[] : [];
  const submitted = value.submitted as { summary?: unknown; values?: unknown } | undefined;
  const parts = [
    typeof head?.title === 'string' ? head.title : '',
    changes.length ? `the user changed ${changes.map(change => `${change.id} from ${change.from ?? 'unset'} to ${change.to}`).join(', ')}` : '',
    submitted ? `submitted ${JSON.stringify(submitted.values ?? {})}` : '',
  ].filter(Boolean);
  return parts.length ? parts.join('; ') : null;
}

// How many stays the card listed, then how many the user recorded, and whether they undid it.
function backfillSummary(value: Record<string, unknown>): string | null {
  if (!Array.isArray(value.stays)) return null;
  const asked = `${value.stays.length} stays to fill in`;
  const outcome = value.outcome as { created?: unknown[]; undone?: boolean } | undefined;
  if (!outcome) return asked;
  return `${asked}; recorded ${outcome.created?.length ?? 0}${outcome.undone ? '; undone by the user' : ''}`;
}

// What the card asked for, then what the user's answer did: rows applied or skipped, and whether they undid it.
function expenseChangesSummary(value: Record<string, unknown>): string | null {
  if (!Array.isArray(value.changes)) return null;
  const counts = new Map<string, number>();
  for (const change of value.changes as { op?: unknown }[]) counts.set(String(change.op), (counts.get(String(change.op)) ?? 0) + 1);
  const asked = `${value.changes.length} changes: ${[...counts].map(([op, count]) => `${op} ${count}`).join(', ')}`;
  const outcome = value.outcome as { applied?: unknown[]; skipped?: Record<string, unknown>; undone?: boolean } | undefined;
  if (!outcome) return asked;
  const skipped = Object.keys(outcome.skipped ?? {}).length;
  const done = `applied ${outcome.applied?.length ?? 0} of ${value.changes.length}${skipped ? `, ${skipped} skipped` : ''}`;
  return `${asked}; ${done}${outcome.undone ? '; undone by the user' : ''}`;
}

export async function proposalCardsText(reader: LedgerReader, conversationId: string): Promise<string | null> {
  const cards = await reader.proposalCards(conversationId);
  if (!cards.length) return null;
  return element('cards', cards.map(card => {
    // A feedback card is accepted by sending it.
    // A direct operation has run: pending means the user can still undo it, dismissed that they did.
    const state = card.kind === 'feedback' && card.state === 'accepted' ? 'sent'
      : card.kind === 'operationDone' ? { pending: 'undo available', accepted: 'done', dismissed: 'undone by the user' }[card.state ?? 'pending'] ?? card.state
      : card.state ?? 'pending';
    const label = [CARD_KIND[card.kind] ?? card.kind, state].join(', ')
      + (card.requestedBy ? `; asked by ${card.requestedBy}` : '')
      + (card.targetLedgerName != null ? `; ledger: ${card.targetLedgerName}` : '');
    const summary = cardSummary(card.kind, card.payload);
    return esc(`- card ${card.id} (${label})${summary ? `: ${summary}` : ''}`);
  }).join('\n'));
}
