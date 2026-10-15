import { graphemeCount } from '../../foundation.ts';

const D = '(\\d{1,2})';

function asciiDigits(raw: string): string | null {
  let out = '';
  for (const char of raw) {
    if (/\p{Nd}/u.test(char)) {
      const folded = char.normalize('NFKC');
      if (!/^[0-9]$/.test(folded)) return null;
      out += folded;
    } else out += char;
  }
  return out;
}

function daysIn(year: number, month: number): number {
  const date = new Date(0);
  date.setUTCFullYear(year, month, 0);
  return date.getUTCDate();
}

function wallParts(ms: number, timeZone: string): number[] {
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-US', {
    timeZone, year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric', hourCycle: 'h23', era: 'short',
  }).formatToParts(new Date(ms)).map(part => [part.type, part.value]));
  return [Number(parts.year), Number(parts.month), Number(parts.day), Number(parts.hour), Number(parts.minute), Number(parts.second)];
}

function localToEpoch(fields: number[], timeZone: string): number | null {
  const [year, month, day, hour, minute, second] = fields;
  const wall = new Date(0);
  wall.setUTCFullYear(year, month - 1, day);
  wall.setUTCHours(hour, minute, second, 0);
  const naive = wall.getTime();
  const candidates = new Set<number>();
  for (const probe of [naive - 86_400_000, naive, naive + 86_400_000]) {
    const [y, mo, d, h, mi, s] = wallParts(probe, timeZone);
    const shown = new Date(0);
    shown.setUTCFullYear(y, mo - 1, d);
    shown.setUTCHours(h, mi, s, 0);
    candidates.add(naive - (shown.getTime() - probe));
  }
  const valid = [...candidates].filter(ms => wallParts(ms, timeZone).join() === fields.join()).sort((a, b) => a - b);
  return valid.length ? valid[0] : null;
}

export function parseExpenseDate(raw: string, timeZone: string): number | null {
  const count = graphemeCount(raw);
  const text = asciiDigits(raw);
  if (text === null) return null;
  const pattern = count > 16 ? `^(\\d{1,4})-${D}-${D}T${D}:${D}:${D}$` : count > 10 ? `^(\\d{1,4})-${D}-${D}T${D}:${D}$` : `^(\\d{1,4})-${D}-${D}$`;
  const match = new RegExp(pattern).exec(text);
  if (!match) return null;
  const [year, month, day, hour = 0, minute = 0, second = 0] = match.slice(1).map(v => (v === undefined ? 0 : Number(v)));
  if (year < 1 || month < 1 || month > 12 || day < 1 || day > daysIn(year, month) || hour > 23 || minute > 59 || second > 59) return null;
  return localToEpoch([year, month, day, hour, minute, second], timeZone);
}

export function isLedgerDay(raw: string): boolean {
  if (graphemeCount(raw) !== 10) return false;
  const text = asciiDigits(raw);
  const match = text === null ? null : /^(\d{1,4})-(\d{1,2})-(\d{1,2})$/.exec(text);
  if (!match) return false;
  const month = Number(match[2]);
  const day = Number(match[3]);
  return month >= 1 && month <= 12 && day >= 1 && day <= 31;
}
