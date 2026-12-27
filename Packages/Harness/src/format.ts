const EXPONENTS: Record<string, number> = { JPY: 0, KRW: 0, VND: 0, CLP: 0, ISK: 0, BHD: 3, KWD: 3, OMR: 3, JOD: 3, TND: 3 };

export function currencyExponent(code: string): number {
  return EXPONENTS[code.toUpperCase()] ?? 2;
}

export function formatMoney(minor: bigint, currency: string, locale: string): string {
  const exponent = currencyExponent(currency);
  const value = Number(minor) / 10 ** exponent;
  return new Intl.NumberFormat(locale, {
    style: 'currency', currency, minimumFractionDigits: exponent, maximumFractionDigits: exponent,
  }).format(value);
}

export function formatDecimal(minor: bigint, currency: string): string {
  const exponent = currencyExponent(currency);
  const sign = minor < 0n ? '-' : '';
  const digits = (minor < 0n ? -minor : minor).toString().padStart(exponent + 1, '0');
  return exponent ? `${sign}${digits.slice(0, -exponent)}.${digits.slice(-exponent)}` : `${sign}${digits}`;
}

export function parseStoredDate(text: string): number {
  return Date.parse(text.replace(' ', 'T') + 'Z');
}

function zoneOrFallback(timeZone: string, fallback: string): string {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone });
    return timeZone;
  } catch {
    return fallback;
  }
}

const partFormatters = new Map<string, Intl.DateTimeFormat>();

function parts(ms: number, timeZone: string): Record<string, string> {
  let formatter = partFormatters.get(timeZone);
  if (!formatter) {
    formatter = new Intl.DateTimeFormat('en-US', {
      timeZone, year: 'numeric', month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23',
    });
    partFormatters.set(timeZone, formatter);
  }
  return Object.fromEntries(formatter.formatToParts(new Date(ms)).map(part => [part.type, part.value]));
}

/** An expense stored at exactly local midnight in its own time zone was recorded without a time of day (LocalClock.isDateOnly in Swift). */
export function isDateOnly(ms: number, timeZone: string): boolean {
  if (ms % 1000 !== 0) return false;
  let p: Record<string, string>;
  try { p = parts(ms, timeZone); } catch { return false; }
  return p.hour === '00' && p.minute === '00' && p.second === '00';
}

/** YYYY-MM-DD of a moment in a time zone. */
export function formatLocalDate(ms: number, timeZone: string): string {
  const p = parts(ms, timeZone);
  return `${p.year.padStart(4, '0')}-${p.month.padStart(2, '0')}-${p.day.padStart(2, '0')}`;
}

export function formatMonthDayTime(ms: number, timeZone: string, fallbackZone: string): string {
  const p = parts(ms, zoneOrFallback(timeZone, fallbackZone));
  return `${p.month}/${p.day} ${p.hour}:${p.minute}`;
}

/** M/D, plus HH:mm unless the moment is a date-only expense in `storedZone`. */
export function formatExpenseWhen(ms: number, storedZone: string | null, fallbackZone: string): string {
  if (storedZone != null && isDateOnly(ms, storedZone)) {
    const p = parts(ms, storedZone);
    return `${p.month}/${p.day}`;
  }
  return formatMonthDayTime(ms, storedZone ?? fallbackZone, fallbackZone);
}

export function formatISO8601(ms: number, timeZone: string): string {
  const seconds = Math.floor(ms / 1000) * 1000;
  const p = parts(seconds, timeZone);
  const wall = Date.UTC(Number(p.year), Number(p.month) - 1, Number(p.day), Number(p.hour), Number(p.minute), Number(p.second));
  const offset = Math.round((wall - seconds) / 60000);
  const pad = (value: number | string, width = 2) => String(value).padStart(width, '0');
  const zone = offset === 0 ? 'Z' : `${offset < 0 ? '-' : '+'}${pad(Math.floor(Math.abs(offset) / 60))}:${pad(Math.abs(offset) % 60)}`;
  return `${pad(p.year, 4)}-${pad(p.month)}-${pad(p.day)}T${pad(p.hour)}:${pad(p.minute)}:${pad(p.second)}${zone}`;
}

export function formatNumericDate(ms: number, timeZone: string, locale: string): string {
  return new Intl.DateTimeFormat(locale, { timeZone, year: 'numeric', month: 'numeric', day: 'numeric' }).format(new Date(ms));
}

export function normalizeDecimal(text: string): string {
  const match = /^([+-]?)(\d*)(?:\.(\d*))?$/.exec(text.trim());
  if (!match) return text;
  const integer = match[2].replace(/^0+(?=\d)/, '') || '0';
  const fraction = (match[3] ?? '').replace(/0+$/, '');
  const body = fraction ? `${integer}.${fraction}` : integer;
  return match[1] === '-' && body !== '0' ? `-${body}` : body;
}

function rational(text: string): [bigint, bigint] {
  const normalized = normalizeDecimal(text);
  const negative = normalized.startsWith('-');
  const [integer, fraction = ''] = normalized.replace('-', '').split('.');
  const numerator = BigInt(integer + fraction) * (negative ? -1n : 1n);
  return [numerator, 10n ** BigInt(fraction.length)];
}

export function convertMinor(minor: bigint, from: string, to: string, rate: string): bigint {
  const [num, den] = rational(rate);
  const numerator = minor * num * 10n ** BigInt(currencyExponent(to));
  const denominator = den * 10n ** BigInt(currencyExponent(from));
  const quotient = numerator / denominator;
  const remainder = numerator % denominator;
  const twice = (remainder < 0n ? -remainder : remainder) * 2n;
  if (twice < denominator) return quotient;
  return numerator < 0n ? quotient - 1n : quotient + 1n;
}

export function compareSwiftStrings(a: string, b: string): number {
  const x = [...a.normalize('NFC')].map(char => char.codePointAt(0)!);
  const y = [...b.normalize('NFC')].map(char => char.codePointAt(0)!);
  for (let index = 0; index < Math.min(x.length, y.length); index++) {
    if (x[index] !== y[index]) return x[index] - y[index];
  }
  return x.length - y.length;
}
