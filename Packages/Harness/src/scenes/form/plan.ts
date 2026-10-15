import { trimSwift } from '../../foundation.ts';
import { isLedgerDay } from '../../tools/support/dates.ts';
import { PLAN_KINDS, malformed, object, optionalString, string } from '../../tools/support/parse.ts';

export function decodePlanDraft(args: unknown) {
  const source = object(args);
  const text = (key: string) => {
    const value = optionalString(source, key);
    return value === undefined ? undefined : trimSwift(value, 'whitespacesAndNewlines') || undefined;
  };
  const kind = string(source, 'kind');
  const title = text('title');
  if (!PLAN_KINDS.includes(kind) || !title) malformed();
  const day = (key: string) => { const value = text(key); return value !== undefined && isLedgerDay(value) ? value : undefined; };
  const clock = (key: string) => { const value = text(key); return value !== undefined && /^([01]\d|2[0-3]):[0-5]\d$/.test(value) ? value : undefined; };
  const zone = (key: string) => { const value = text(key); return value !== undefined && /^[A-Za-z_]+(\/[A-Za-z0-9_+-]+)+$/.test(value) ? value : undefined; };
  const place = (key: string) => {
    const raw = source[key];
    if (raw === undefined || raw === null) return undefined;
    const hint = object(raw);
    const field = (name: string) => { const value = optionalString(hint, name); return value === undefined ? undefined : trimSwift(value, 'whitespacesAndNewlines') || undefined; };
    const name = field('name');
    return name ? { name, branch: field('branch'), address: field('address'), area: field('area') } : undefined;
  };
  return {
    kind, title, startDate: day('startDate'), startTime: clock('startTime'), endDate: day('endDate'), endTime: clock('endTime'),
    timeZone: zone('timeZone'), endTimeZone: zone('endTimeZone'), confirmation: text('confirmation'), note: text('note'),
    place: place('place'), endPlace: place('endPlace'),
  };
}
