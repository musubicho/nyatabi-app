import { element, esc } from '../context/tags.ts';
import { formatDecimal, parseStoredDate } from '../format.ts';
import type { Env, LedgerFacts, Row } from '../ports.ts';

export type TripPhase = { kind: 'before'; daysLeft: number } | { kind: 'during'; day: number; total: number } | { kind: 'after' };

const WEEKDAY = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MAX_LINES = 80;
const MAX_CHARS = 4000;
const MAX_IDEAS = 20;

function dayNumber(date: string): number {
  const [y, m, d] = date.split('-').map(Number);
  return Date.UTC(y, m - 1, d) / 86_400_000;
}

function localDate(ms: number, timeZone: string): string {
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-US', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' })
    .formatToParts(new Date(ms)).map(part => [part.type, part.value]));
  return `${p.year}-${p.month}-${p.day}`;
}

export function tripZone(ledger: Row, fallback: string): string {
  const zone = ledger.timeZone as string | null;
  if (!zone) return fallback;
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: zone });
    return zone;
  } catch {
    return fallback;
  }
}

export function tripPhase(ledger: Row, now: number, fallbackZone: string): TripPhase | null {
  const start = ledger.startsOn as string | null;
  const end = ledger.endsOn as string | null;
  if (start == null || end == null) return null;
  const today = dayNumber(localDate(now, tripZone(ledger, fallbackZone)));
  if (today < dayNumber(start)) return { kind: 'before', daysLeft: dayNumber(start) - today };
  if (today > dayNumber(end)) return { kind: 'after' };
  return { kind: 'during', day: today - dayNumber(start) + 1, total: dayNumber(end) - dayNumber(start) + 1 };
}

function monthDay(date: string): string {
  const [, m, d] = date.split('-').map(Number);
  return `${m}/${d}`;
}

function dayLabel(date: string): string {
  return `${monthDay(date)} ${WEEKDAY[(dayNumber(date) % 7 + 11) % 7]}`;
}

function lodgingState(plan: Row, facts: LedgerFacts, place: Row | undefined): string | null {
  if (plan.kind !== 'lodging') return null;
  const paid = facts.expenses.filter(({ expense }) => expense.planId === plan.id && expense.deletedAt == null);
  if (paid.length) {
    return 'booked: ' + paid.map(({ expense, lines }) =>
      `${expense.merchant} ${formatDecimal(lines.reduce((sum, line) => sum + BigInt(line.amountMinor as string), 0n), expense.currency as string)} ${expense.currency}`).join(', ');
  }
  return !place && plan.confirmation == null ? 'not booked' : null;
}

function details(plan: Row, facts: LedgerFacts, places: Map<string, Row>, withNote: boolean): string {
  const place = plan.placeId == null ? undefined : places.get(plan.placeId as string);
  const parts = [plan.kind as string];
  if (place && place.name !== plan.title) parts.push(place.name as string);
  const lodging = lodgingState(plan, facts, place);
  if (lodging) parts.push(lodging);
  const note = withNote && plan.note ? `; ${plan.note}` : '';
  return ` (${parts.join(' · ')}${note})`;
}

function planLine(plan: Row, facts: LedgerFacts, places: Map<string, Row>, withNote: boolean): string {
  const start = plan.startDate as string;
  const end = plan.endDate as string | null;
  const multiDay = end != null && end !== start;
  const when = multiDay ? `${monthDay(start)}–${monthDay(end)}` : dayLabel(start);
  const time = plan.startTime == null ? '' : ` ${plan.startTime}${plan.endTime != null && !multiDay ? `–${plan.endTime}` : ''}`;
  return esc(`- ${when}${time} ${plan.title}${details(plan, facts, places, withNote)}${plan.canceledAt != null ? ' [canceled]' : ''}`);
}

function backupLines(plan: Row, facts: LedgerFacts, places: Map<string, Row>): string[] {
  return (facts.alternatives ?? [])
    .filter(row => row.planId === plan.id && row.deletedAt == null)
    .sort((a, b) => Number(a.sortIndex ?? 0) - Number(b.sortIndex ?? 0))
    .map(row => {
      const time = row.startTime == null ? '' : ` ${row.startTime}${row.endTime != null ? `–${row.endTime}` : ''}`;
      const swapped = row.swapReason == null ? '' : ` [swapped out: ${row.swapReason}]`;
      return esc(`  - Backup: ${row.title}${time}${details(row, facts, places, true)}${swapped}`);
    });
}

function countLine(date: string, plans: Row[]): string | null {
  const live = plans.filter(plan => plan.canceledAt == null).length;
  return live ? `- ${dayLabel(date)}: ${live} plans` : null;
}

function paidLodging(facts: LedgerFacts, env: Env): string[] {
  return facts.expenses
    .filter(({ expense }) => expense.category === 'lodging' && expense.planId == null && expense.deletedAt == null)
    .map(({ expense }) => {
      const zone = (expense.timeZone as string | null) ?? env.timeZone;
      const day = (value: unknown) => monthDay(localDate(parseStoredDate(value as string), zone));
      const range = expense.endsAt != null ? `${day(expense.occurredAt)}–${day(expense.endsAt)}` : day(expense.occurredAt);
      return esc(`- Paid lodging: ${expense.merchant} ${range}`);
    });
}

export function plansText(facts: LedgerFacts, env: Env): string | null {
  const phase = tripPhase(facts.ledger, env.now, env.timeZone);
  if (!phase) return null;
  const zone = tripZone(facts.ledger, env.timeZone);
  const wrap = (lines: string[]) => element('plans', lines.join('\n'), { timezone: zone });
  const places = new Map(facts.places.map(row => [row.id as string, row]));
  const live = (facts.plans ?? []).filter(plan => plan.deletedAt == null);
  const dated = live.filter(plan => plan.startDate != null).sort((a, b) =>
    (a.startDate as string).localeCompare(b.startDate as string)
    || ((a.startTime as string | null) ?? '').localeCompare((b.startTime as string | null) ?? '')
    || String(a.createdAt).localeCompare(String(b.createdAt)));
  const ideas = live.filter(plan => plan.startDate == null && plan.canceledAt == null)
    .sort((a, b) => String(a.createdAt).localeCompare(String(b.createdAt)));
  const paid = paidLodging(facts, env);
  if (!dated.length && !ideas.length) return wrap(['No plans yet.', ...paid]);

  const days = new Map<string, Row[]>();
  for (const plan of dated) days.set(plan.startDate as string, [...(days.get(plan.startDate as string) ?? []), plan]);

  if (phase.kind === 'after') {
    const lines = [...days].map(([date, list]) => countLine(date, list)).filter((line): line is string => line != null);
    if (ideas.length) lines.push(`- Ideas: ${ideas.length}`);
    return wrap(lines);
  }

  const today = localDate(env.now, zone);
  const tomorrow = new Date((dayNumber(today) + 1) * 86_400_000).toISOString().slice(0, 10);
  const noted = (date: string) => phase.kind === 'before' || date === today || date === tomorrow;
  const blocks = [...days].map(([date, list]) => ({ date, full: list.flatMap(plan => [planLine(plan, facts, places, noted(date)), ...backupLines(plan, facts, places)]), count: countLine(date, list) }));
  const collapsed = new Set<string>();
  const ideaLines = ideas.slice(0, MAX_IDEAS)
    .map(plan => esc(phase.kind === 'before' ? `- Idea: ${plan.title}${details(plan, facts, places, true)}` : `- Idea: ${plan.title}`));
  if (ideas.length > MAX_IDEAS) ideaLines.push(`- ${ideas.length - MAX_IDEAS} more ideas`);
  const render = () => [
    ...blocks.flatMap(block => collapsed.has(block.date) ? (block.count ? [block.count] : []) : block.full),
    ...ideaLines,
    ...paid,
  ];
  const distance = (date: string) => Math.abs(dayNumber(date) - dayNumber(today));
  const byDistance = [...blocks].sort((a, b) => distance(b.date) - distance(a.date) || b.date.localeCompare(a.date));
  let lines = render();
  for (const block of byDistance) {
    if (lines.length <= MAX_LINES && lines.join('\n').length <= MAX_CHARS) break;
    collapsed.add(block.date);
    lines = render();
  }
  return wrap(lines);
}
