import { currencyExponent } from '../../format.ts';
import { caseInsensitiveEqual, graphemeCount, trimSwift } from '../../foundation.ts';
import type { Row } from '../../ports.ts';
import { isLedgerDay } from './dates.ts';

export class ProposalFailure extends Error {}

export const fail = (message: string): never => { throw new ProposalFailure(message); };
export const malformed = () => fail('卡片内容无法解析');
const unknownMember = (name: string) => fail(`找不到成员「${name}」`);
export const invalidAmount = (text: string) => fail(`金额无效：${text}`);
export const invalidCurrency = (code: string) => fail(`币种无效：${code}`);
export const invalidDate = (raw: string) => fail(`时间无效：${raw}`);

export type Json = Record<string, unknown>;

export function object(value: unknown): Json {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? (value as Json) : malformed();
}

export function string(source: Json, key: string): string {
  const value = source[key];
  return typeof value === 'string' ? value : malformed();
}

export function optionalString(source: Json, key: string): string | undefined {
  const value = source[key];
  if (value === undefined || value === null) return undefined;
  return typeof value === 'string' ? value : malformed();
}

export function optionalArray<T>(source: Json, key: string, item: (value: unknown) => T): T[] | undefined {
  const value = source[key];
  if (value === undefined || value === null) return undefined;
  return Array.isArray(value) ? value.map(item) : malformed();
}

export const asString = (value: unknown): string => (typeof value === 'string' ? value : malformed());

export type Treat = { by: string; for?: string[] };
export function optionalTreat(source: Json): Treat | undefined {
  if (source.treat === undefined || source.treat === null) return undefined;
  const treat = object(source.treat);
  return { by: string(treat, 'by'), for: optionalArray(treat, 'for', asString) };
}
export const invalidTreat = () => fail('treat.by and every name in treat.for must share this line; treat.for cannot include treat.by or be empty');

export function optionalInteger(source: Json, key: string): number | undefined {
  const value = source[key];
  if (value === undefined || value === null) return undefined;
  return typeof value === 'number' && Number.isInteger(value) ? value : malformed();
}

export function parseMinor(text: string, currency: string): bigint | null {
  const match = /^([0-9]+)(?:\.([0-9]+))?$/.exec(trimSwift(text, 'whitespaces'));
  if (!match) return null;
  const exponent = currencyExponent(currency);
  const fraction = match[2] ?? '';
  if (/[1-9]/.test(fraction.slice(exponent))) return null;
  const minor = BigInt(match[1] + fraction.slice(0, exponent).padEnd(exponent, '0'));
  return minor > 0n && minor <= 9223372036854775807n ? minor : null;
}

export const code = (currency: string) => trimSwift(currency, 'whitespaces').toUpperCase();

export function resolver(participants: Row[]) {
  return (name: string): string => {
    const key = trimSwift(name, 'whitespaces');
    const matches = participants.filter(p => caseInsensitiveEqual(p.name as string, key));
    if (matches.length > 1) fail(`有多位「${key}」，请用不同的昵称区分`);
    return matches.length ? (matches[0].id as string) : unknownMember(key);
  };
}

export const planKey = (title: string) => trimSwift(title, 'whitespacesAndNewlines').toLowerCase();

export function findPlan(plans: Row[], title: string, date: string | undefined): Row[] {
  return plans.filter(plan => plan.deletedAt == null && planKey(plan.title as string) === planKey(title) && (date === undefined || plan.startDate === date));
}

export function planNotFound(name: string, plans: Row[]): never {
  const titled = plans.find(plan => plan.deletedAt == null && planKey(name).endsWith(` ${planKey(plan.title as string)}`));
  return fail(`找不到行程「${name}」，plan 只写 <plans> 里日期后面的标题${titled ? `「${titled.title}」` : ''}`);
}

export const isCurrencyCode = (value: string) => graphemeCount(value) === 3 && /^[A-Z]{3}$/.test(value);

export function isTimeZone(zone: string): boolean {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: zone });
    return zone.includes('/') || zone === 'UTC';
  } catch {
    return false;
  }
}

export function validateStays(stays: { area: string; checkIn: string; checkOut: string }[], start?: string, end?: string): void {
  if (start === undefined || end === undefined) fail('住宿分段需要先定开始和结束日期');
  const sorted = [...stays].sort((a, b) => a.checkIn.localeCompare(b.checkIn));
  sorted.forEach((stay, index) => {
    if (!stay.area) fail('住宿分段要写住在哪一片');
    for (const date of [stay.checkIn, stay.checkOut]) if (!isLedgerDay(date)) invalidDate(date);
    if (stay.checkOut <= stay.checkIn) fail(`「${stay.area}」退房要晚于入住`);
    if (stay.checkIn < start! || stay.checkOut > end!) fail(`「${stay.area}」不在行程日期 ${start} 至 ${end} 之内`);
    const previous = sorted[index - 1];
    if (previous && stay.checkIn < previous.checkOut) fail(`「${stay.area}」和「${previous.area}」的日期重叠了`);
  });
}

export const PLAN_KINDS = ['flight', 'train', 'bus', 'lodging', 'meal', 'sight', 'other'];

export const TIME = /^([01][0-9]|2[0-3]):[0-5][0-9]$/;

export function validatePlanItem(plan: Json, ledger: Row | undefined): { kind: string; title: string } {
  const kind = string(plan, 'kind');
  if (!PLAN_KINDS.includes(kind)) fail(`行程类型无效：${kind}`);
  const title = trimSwift(string(plan, 'title'), 'whitespacesAndNewlines');
  if (!title) fail('行程标题不能为空');
  if (plan.place !== undefined && plan.place !== null) string(object(plan.place), 'name');
  optionalString(plan, 'note');
  const startDate = optionalString(plan, 'startDate');
  const endDate = optionalString(plan, 'endDate');
  for (const date of [startDate, endDate]) if (date !== undefined && !isLedgerDay(date)) fail(`日期无效：${date}`);
  for (const time of [optionalString(plan, 'startTime'), optionalString(plan, 'endTime')]) {
    if (time === undefined) continue;
    if (!TIME.test(time)) fail(`时刻无效：${time}`);
    if (startDate === undefined) fail(`「${title}」有时刻但没有日期`);
  }
  if (endDate !== undefined && (startDate === undefined || endDate < startDate)) fail(`「${title}」结束早于开始`);
  if (kind === 'lodging' && endDate !== undefined && endDate === startDate) fail(`「${title}」退房要晚于入住`);
  const startTime = optionalString(plan, 'startTime');
  const endTime = optionalString(plan, 'endTime');
  if ((endDate ?? startDate) === startDate && startTime !== undefined && endTime !== undefined && endTime < startTime) fail(`「${title}」结束早于开始`);
  const start = ledger?.startsOn as string | null | undefined;
  const end = ledger?.endsOn as string | null | undefined;
  if (startDate !== undefined && start != null && end != null && (startDate < start || (endDate ?? startDate) > end)) {
    fail(`「${title}」不在行程日期 ${start} 至 ${end} 之内`);
  }
  return { kind, title };
}
