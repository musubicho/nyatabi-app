import { formatISO8601 } from '../format.ts';
import type { Env, LedgerFacts, Row } from '../ports.ts';

export type TripPhase = { kind: 'before'; daysLeft: number } | { kind: 'during'; day: number; total: number } | { kind: 'after' };

const KIND: Record<string, string> = { flight: '航班', train: '火车', bus: '巴士', lodging: '住宿', meal: '餐饮', sight: '游玩', other: '其他' };
const WEEKDAY = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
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

export function phaseText(phase: TripPhase): string {
  switch (phase.kind) {
    case 'before': return `出发前，还有 ${phase.daysLeft} 天`;
    case 'during': return `旅行第 ${phase.day} 天（共 ${phase.total} 天）`;
    case 'after': return '旅行已结束';
  }
}

export function clockText(env: Env, ledger: Row | null): string {
  const iso = formatISO8601(env.now, env.timeZone);
  const date = iso.slice(0, 10);
  const phase = ledger ? tripPhase(ledger, env.now, env.timeZone) : null;
  const now = `现在：${date} ${WEEKDAY[new Date(`${date}T00:00:00Z`).getUTCDay()]} ${iso.slice(11, 16)}（${env.timeZone}）`;
  return phase ? `${now}；${phaseText(phase)}` : now;
}

function monthDay(date: string): string {
  const [, m, d] = date.split('-').map(Number);
  return `${m}/${d}`;
}

function dayLabel(date: string): string {
  return `${monthDay(date)} ${WEEKDAY[(dayNumber(date) % 7 + 11) % 7]}`;
}

function details(plan: Row, places: Map<string, Row>, withNote: boolean): string {
  const place = plan.placeId == null ? undefined : places.get(plan.placeId as string);
  const parts = [KIND[plan.kind as string] ?? KIND.other];
  if (place && place.name !== plan.title) parts.push(place.name as string);
  if (plan.kind === 'lodging' && !place && plan.confirmation == null) parts.push('未订');
  const note = withNote && plan.note ? `；${plan.note}` : '';
  return `（${parts.join(' · ')}${note}）`;
}

function planLine(plan: Row, places: Map<string, Row>, withNote: boolean): string {
  const start = plan.startDate as string;
  const end = plan.endDate as string | null;
  const multiDay = end != null && end !== start;
  const when = multiDay ? `${monthDay(start)}–${monthDay(end)}` : dayLabel(start);
  const time = plan.startTime == null ? '' : ` ${plan.startTime}${plan.endTime != null && !multiDay ? `–${plan.endTime}` : ''}`;
  return `- ${when}${time} ${plan.title}${details(plan, places, withNote)}${plan.canceledAt != null ? '[已取消]' : ''}`;
}

function countLine(date: string, plans: Row[]): string | null {
  const live = plans.filter(plan => plan.canceledAt == null).length;
  return live ? `- ${dayLabel(date)}：${live} 项` : null;
}

export function plansText(facts: LedgerFacts, env: Env): string | null {
  const phase = tripPhase(facts.ledger, env.now, env.timeZone);
  if (!phase) return null;
  const places = new Map(facts.places.map(row => [row.id as string, row]));
  const live = (facts.plans ?? []).filter(plan => plan.deletedAt == null);
  const dated = live.filter(plan => plan.startDate != null).sort((a, b) =>
    (a.startDate as string).localeCompare(b.startDate as string)
    || ((a.startTime as string | null) ?? '').localeCompare((b.startTime as string | null) ?? '')
    || String(a.createdAt).localeCompare(String(b.createdAt)));
  const ideas = live.filter(plan => plan.startDate == null && plan.canceledAt == null)
    .sort((a, b) => String(a.createdAt).localeCompare(String(b.createdAt)));
  if (!dated.length && !ideas.length) return '行程：还没有安排';

  const days = new Map<string, Row[]>();
  for (const plan of dated) days.set(plan.startDate as string, [...(days.get(plan.startDate as string) ?? []), plan]);

  if (phase.kind === 'after') {
    const lines = [...days].map(([date, list]) => countLine(date, list)).filter((line): line is string => line != null);
    if (ideas.length) lines.push(`- 想去：${ideas.length} 项`);
    return ['行程：', ...lines].join('\n');
  }

  const today = localDate(env.now, tripZone(facts.ledger, env.timeZone));
  const tomorrow = new Date((dayNumber(today) + 1) * 86_400_000).toISOString().slice(0, 10);
  const noted = (date: string) => phase.kind === 'before' || date === today || date === tomorrow;
  const blocks = [...days].map(([date, list]) => ({ date, full: list.map(plan => planLine(plan, places, noted(date))), count: countLine(date, list) }));
  const collapsed = new Set<string>();
  const ideaLines = ideas.slice(0, MAX_IDEAS).map(plan => phase.kind === 'before' ? `- 想去：${plan.title}${details(plan, places, true)}` : `- 想去：${plan.title}`);
  if (ideas.length > MAX_IDEAS) ideaLines.push(`- 还有 ${ideas.length - MAX_IDEAS} 项想去`);
  const render = () => [
    ...blocks.flatMap(block => collapsed.has(block.date) ? (block.count ? [block.count] : []) : block.full),
    ...ideaLines,
  ];
  const distance = (date: string) => Math.abs(dayNumber(date) - dayNumber(today));
  const byDistance = [...blocks].sort((a, b) => distance(b.date) - distance(a.date) || b.date.localeCompare(a.date));
  let lines = render();
  for (const block of byDistance) {
    if (lines.length <= MAX_LINES && lines.join('\n').length <= MAX_CHARS) break;
    collapsed.add(block.date);
    lines = render();
  }
  return ['行程：', ...lines].join('\n');
}
