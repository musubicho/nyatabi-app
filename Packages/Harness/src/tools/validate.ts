import { currencyExponent } from '../format.ts';
import { caseInsensitiveEqual, graphemeCount, trimSwift } from '../foundation.ts';
import type { Env, LedgerFacts, LedgerReader, Row, ToolOutcome } from '../ports.ts';
import { CATEGORY_IDS } from '../ledger/context.ts';
import { PLAN_CHANGE_ACTIONS } from './definitions/index.ts';
import { isLedgerDay, parseExpenseDate } from './dates.ts';
import { isGuest } from '../ledger/facts.ts';

export class ProposalFailure extends Error {}

const fail = (message: string): never => { throw new ProposalFailure(message); };
const malformed = () => fail('卡片内容无法解析');
const unknownMember = (name: string) => fail(`找不到成员「${name}」`);
const invalidAmount = (text: string) => fail(`金额无效：${text}`);
const invalidCurrency = (code: string) => fail(`币种无效：${code}`);
const invalidDate = (raw: string) => fail(`时间无效：${raw}`);

export const COVERS = ['snow', 'camping', 'island', 'hotpot', 'cake', 'beer', 'apartment', 'couple', 'family', 'football', 'hongbao', 'cart', 'fuji', 'city', 'suitcase', 'notebook'];

type Json = Record<string, unknown>;

function object(value: unknown): Json {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? (value as Json) : malformed();
}

function string(source: Json, key: string): string {
  const value = source[key];
  return typeof value === 'string' ? value : malformed();
}

function optionalString(source: Json, key: string): string | undefined {
  const value = source[key];
  if (value === undefined || value === null) return undefined;
  return typeof value === 'string' ? value : malformed();
}

function optionalArray<T>(source: Json, key: string, item: (value: unknown) => T): T[] | undefined {
  const value = source[key];
  if (value === undefined || value === null) return undefined;
  return Array.isArray(value) ? value.map(item) : malformed();
}

const asString = (value: unknown): string => (typeof value === 'string' ? value : malformed());

type Treat = { by: string; for?: string[] };
function optionalTreat(source: Json): Treat | undefined {
  if (source.treat === undefined || source.treat === null) return undefined;
  const treat = object(source.treat);
  return { by: string(treat, 'by'), for: optionalArray(treat, 'for', asString) };
}
const invalidTreat = () => fail('treat.by and every name in treat.for must share this line; treat.for cannot include treat.by or be empty');

function optionalInteger(source: Json, key: string): number | undefined {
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

const code = (currency: string) => trimSwift(currency, 'whitespaces').toUpperCase();

function resolver(participants: Row[]) {
  return (name: string): string => {
    const key = trimSwift(name, 'whitespaces');
    const matches = participants.filter(p => caseInsensitiveEqual(p.name as string, key));
    if (matches.length > 1) fail(`有多位「${key}」，请用不同的昵称区分`);
    return matches.length ? (matches[0].id as string) : unknownMember(key);
  };
}

const planKey = (title: string) => trimSwift(title, 'whitespacesAndNewlines').toLowerCase();

export function findPlan(plans: Row[], title: string, date: string | undefined): Row[] {
  return plans.filter(plan => plan.deletedAt == null && planKey(plan.title as string) === planKey(title) && (date === undefined || plan.startDate === date));
}

function planNotFound(name: string, plans: Row[]): never {
  const titled = plans.find(plan => plan.deletedAt == null && planKey(name).endsWith(` ${planKey(plan.title as string)}`));
  return fail(`找不到行程「${name}」，plan 只写 <plans> 里日期后面的标题${titled ? `「${titled.title}」` : ''}`);
}

function validateExpensePlan(proposal: Json, facts: LedgerFacts | null): void {
  const title = optionalString(proposal, 'plan');
  const date = optionalString(proposal, 'plan_date');
  if (title === undefined) {
    if (date !== undefined) malformed();
    return;
  }
  if (facts?.ledger.startsOn == null) fail('这个账本没有行程');
  const name = trimSwift(title, 'whitespacesAndNewlines');
  const matches = findPlan(facts!.plans ?? [], name, date);
  if (!matches.length) planNotFound(name, facts!.plans ?? []);
  if (matches.length > 1) fail(`有 ${matches.length} 个「${name}」，请用 plan_date 写明是哪一天的`);
  if (matches[0].startDate == null) fail(`「${name}」还没有日期，不能挂`);
  if (matches[0].canceledAt != null) fail(`「${name}」已取消，不能挂`);
}

interface Context {
  reader: LedgerReader;
  env: Env;
  conversationId: string;
}

async function validateExpense(args: Json, ledgerId: string, context: Context): Promise<void> {
  const facts = await context.reader.ledgerFacts(ledgerId);
  if (facts?.ledger.archivedAt != null) fail('This ledger is completed and read-only. Reopen it in the app before making changes.');
  const participants = (facts?.participants ?? []).filter(p => p.deletedAt == null);
  const proposal = object(args);
  string(proposal, 'merchant');
  const amount = string(proposal, 'amount');
  const currency = string(proposal, 'currency');
  const payer = string(proposal, 'payer');
  const receiptId = optionalString(proposal, 'receipt_id');
  const consumers = optionalArray(proposal, 'consumers', asString);
  const treat = optionalTreat(proposal);
  const guests = optionalArray(proposal, 'guests', asString) ?? [];
  const guestNames: string[] = [];
  for (const raw of guests) {
    const name = trimSwift(raw, 'whitespacesAndNewlines');
    if (!name || guestNames.some(guest => caseInsensitiveEqual(guest, name))) fail('来宾名字不能为空或重复');
    guestNames.push(name);
    if (!participants.some(person => caseInsensitiveEqual(person.name as string, name))) {
      participants.push({ id: `new-guest-${guestNames.length}`, name, isGuest: true });
    }
  }
  const defaults = participants.filter(p => !isGuest(p));
  const shares = optionalArray(proposal, 'shares', value => {
    const share = object(value);
    return { member: string(share, 'member'), amount: string(share, 'amount') };
  });
  const items = optionalArray(proposal, 'items', value => {
    const item = object(value);
    return { quantity: optionalInteger(item, 'quantity'), name: string(item, 'name'), amount: string(item, 'amount'),
             consumers: optionalArray(item, 'consumers', asString), treat: optionalTreat(item) };
  });
  const occurredAt = optionalString(proposal, 'occurred_at');
  const endsAt = optionalString(proposal, 'ends_at');
  const originalAmount = optionalString(proposal, 'original_amount');
  const originalCurrency = optionalString(proposal, 'original_currency');
  const addedTax = optionalString(proposal, 'added_tax');
  const includedTax = optionalString(proposal, 'included_tax');
  for (const key of ['payment_method', 'card_network', 'card_last4']) optionalString(proposal, key);
  optionalString(proposal, 'note');
  const category = optionalString(proposal, 'category');
  if (category !== undefined && !CATEGORY_IDS.includes(category)) fail(`category must be one of: ${CATEGORY_IDS.join(', ')}`);
  validateExpensePlan(proposal, facts);
  if (proposal.place !== undefined && proposal.place !== null) {
    const place = object(proposal.place);
    string(place, 'name');
    for (const key of ['branch', 'address', 'phone', 'area']) optionalString(place, key);
  }

  if (receiptId !== undefined) {
    if (!/^[0-9]+$/.test(receiptId) || BigInt(receiptId) > 9223372036854775807n) malformed();
    const receipt = await context.reader.receipt(receiptId, context.conversationId, ledgerId);
    if (!receipt) malformed();
    if (receipt!.expenseId != null || receipt!.planId != null) fail('这张卡片已处理');
  }

  const currencyCode = code(currency);
  if (graphemeCount(currencyCode) !== 3) invalidCurrency(currency);
  const minorUnits = (text: string, unit = currencyCode) => parseMinor(text, unit) ?? invalidAmount(text);
  const minor = minorUnits(amount);
  const addedMinor = addedTax !== undefined ? minorUnits(trimSwift(addedTax, 'whitespaces')) : 0n;
  const includedMinor = includedTax !== undefined ? minorUnits(trimSwift(includedTax, 'whitespaces')) : 0n;
  let itemMinor = minor;
  const resolve = resolver(participants);
  const referenced = new Set([resolve(payer)]);
  const consumerIds = (names: string[] | undefined) => {
    const ids: string[] = [];
    for (const id of (names?.length ? names : defaults.map(p => p.name as string)).map(resolve)) if (!ids.includes(id)) ids.push(id);
    if (!ids.length) fail('账单项目不能为空');
    for (const id of ids) referenced.add(id);
    return ids;
  };
  const checkTreat = (present: string[], lineTreat: Treat | undefined) => {
    if (!lineTreat) return;
    const by = resolve(lineTreat.by);
    const treated = lineTreat.for ? lineTreat.for.map(resolve) : present.filter(id => id !== by);
    if (!present.includes(by) || !treated.length || treated.includes(by) || treated.some(id => !present.includes(id))) invalidTreat();
  };
  if (items !== undefined) {
    if (!items.length) fail('账单项目不能为空');
    let total = 0n;
    itemMinor = 0n;
    for (const item of items) {
      if (!trimSwift(item.name, 'whitespacesAndNewlines')) fail('项目名称不能为空');
      if ((item.quantity ?? 1) <= 0) fail('商品数量必须大于零');
      const value = trimSwift(item.amount, 'whitespaces');
      const discount = value.startsWith('-');
      const magnitude = /^0+(\.0+)?$/.test(value) ? 0n : minorUnits(discount ? value.slice(1) : value);
      total += discount ? -magnitude : magnitude;
      if (!discount) itemMinor += magnitude;
      checkTreat(consumerIds(item.consumers ?? consumers), item.treat ?? treat);
    }
    if (total + addedMinor !== minor) fail('项目金额合计与账单总额不符');
    if (includedMinor > itemMinor) fail('Tax cannot exceed the items');
  } else if (shares !== undefined) {
    if (treat) invalidTreat();
    if (!shares.length) fail('账单项目不能为空');
    const seen = new Set<string>();
    let sum = 0n;
    for (const share of shares) {
      const id = resolve(share.member);
      if (seen.has(id)) fail('每人金额合计与账单总额不符，或成员重复');
      seen.add(id);
      referenced.add(id);
      sum += minorUnits(share.amount);
    }
    if (sum !== minor) fail('每人金额合计与账单总额不符，或成员重复');
  } else {
    checkTreat(consumerIds(consumers), treat);
  }
  if (items === undefined && addedMinor + includedMinor > minor) fail('Tax cannot exceed the items');
  for (const name of guestNames) {
    if (!referenced.has(resolve(name))) fail(`来宾「${name}」还没有选择付款或分摊`);
  }
  const parse = (raw: string) => parseExpenseDate(raw, context.env.timeZone) ?? invalidDate(raw);
  const occurred = occurredAt !== undefined ? parse(occurredAt) : context.env.now;
  const ends = endsAt !== undefined ? parse(endsAt) : undefined;
  if (ends !== undefined && ends < occurred) invalidDate(endsAt!);
  if (originalAmount !== undefined) {
    const originalCode = code(originalCurrency ?? '');
    if (graphemeCount(originalCode) !== 3 || originalCode === currencyCode) invalidCurrency(originalCurrency ?? '');
    minorUnits(originalAmount, originalCode);
  }
}

function validateRepayment(args: Json, participants: Row[]): void {
  const proposal = object(args);
  const from = string(proposal, 'from');
  const to = string(proposal, 'to');
  const amount = string(proposal, 'amount');
  const currency = string(proposal, 'currency');
  optionalString(proposal, 'note');
  const currencyCode = code(currency);
  if (graphemeCount(currencyCode) !== 3) invalidCurrency(currency);
  if (parseMinor(amount, currencyCode) === null) invalidAmount(amount);
  const resolve = resolver(participants);
  if (resolve(from) === resolve(to)) fail('付款人和收款人不能是同一人');
}

const isCurrencyCode = (value: string) => graphemeCount(value) === 3 && /^[A-Z]{3}$/.test(value);

function isTimeZone(zone: string): boolean {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: zone });
    return zone.includes('/') || zone === 'UTC';
  } catch {
    return false;
  }
}

function validateStays(stays: { area: string; checkIn: string; checkOut: string }[], start?: string, end?: string): void {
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

export function decodeLedgerProposal(args: unknown) {
  const proposal = object(args);
  const raw = {
    name: string(proposal, 'name'), note: optionalString(proposal, 'note'), members: optionalArray(proposal, 'members', asString) ?? malformed(),
    currency: string(proposal, 'currency'), settlementCurrency: optionalString(proposal, 'settlementCurrency'),
    startsOn: optionalString(proposal, 'startsOn'), endsOn: optionalString(proposal, 'endsOn'),
    myName: optionalString(proposal, 'myName'), cover: optionalString(proposal, 'cover'),
  };
  const name = trimSwift(raw.name, 'whitespacesAndNewlines');
  if (!name) malformed();
  const myName = raw.myName === undefined ? undefined : trimSwift(raw.myName, 'whitespacesAndNewlines') || undefined;
  const cover = raw.cover !== undefined && COVERS.includes(raw.cover) ? raw.cover : undefined;
  const seen = new Set(myName === undefined ? [] : [myName.toLowerCase()]);
  const members = raw.members.map(m => trimSwift(m, 'whitespacesAndNewlines')).filter(m => {
    if (!m || seen.has(m.toLowerCase())) return false;
    seen.add(m.toLowerCase());
    return true;
  });
  for (const value of [raw.currency, ...(raw.settlementCurrency === undefined ? [] : [raw.settlementCurrency])]) {
    if (!isCurrencyCode(value)) invalidCurrency(value);
  }
  for (const date of [raw.startsOn, raw.endsOn]) if (date !== undefined && !isLedgerDay(date)) invalidDate(date);
  if (raw.startsOn !== undefined && raw.endsOn !== undefined && raw.startsOn > raw.endsOn) invalidDate(raw.endsOn);
  const timeZone = optionalString(proposal, 'timeZone');
  if (timeZone !== undefined && !isTimeZone(timeZone)) fail(`时区无效：${timeZone}`);
  const stays = optionalArray(proposal, 'stays', value => {
    const stay = object(value);
    return { area: trimSwift(string(stay, 'area'), 'whitespacesAndNewlines'), checkIn: string(stay, 'checkIn'), checkOut: string(stay, 'checkOut') };
  });
  if (stays?.length) validateStays(stays, raw.startsOn, raw.endsOn);
  return { ...raw, name, myName, cover, members, timeZone, stays };
}

const PLAN_KINDS = ['flight', 'train', 'bus', 'lodging', 'meal', 'sight', 'other'];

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

async function resolveLedger(reader: LedgerReader, args: Json): Promise<string> {
  const target = object(args).ledger;
  if (typeof target !== 'string') malformed();
  const name = trimSwift(target as string, 'whitespacesAndNewlines');
  if (!name) malformed();
  const key = name.toLowerCase();
  const matches = (await reader.activeLedgers()).filter(l => trimSwift(l.name as string, 'whitespacesAndNewlines').toLowerCase() === key);
  if (!matches.length) fail(`找不到进行中的账本「${name}」，请向用户确认记到哪个账本`);
  if (matches.length > 1) fail(`有多个叫「${name}」的账本，请向用户确认是哪一个`);
  return matches[0].id as string;
}

const TIME = /^([01][0-9]|2[0-3]):[0-5][0-9]$/;

function validatePlanItem(plan: Json, ledger: Row | undefined): { kind: string; title: string } {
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

function validatePlans(args: Json, facts: LedgerFacts | null): void {
  const plans = Array.isArray(args.plans) ? args.plans.map(object) : malformed();
  if (plans.length < 1 || plans.length > 8) fail('一张行程卡片放 1 到 8 条');
  const existing = new Set((facts?.plans ?? []).filter(plan => plan.deletedAt == null).map(plan => planKey(plan.title as string)));
  const seen = new Set<string>();
  for (const plan of plans) {
    const { title } = validatePlanItem(plan, facts?.ledger);
    if (existing.has(planKey(title))) fail(`「${title}」已经在行程里`);
    if (seen.has(planKey(title))) fail(`「${title}」在卡片里重复了`);
    seen.add(planKey(title));
  }
}

const KIND_NAMES: Record<string, string> = { flight: '航班', train: '火车', bus: '巴士', lodging: '住宿', meal: '餐饮', sight: '游玩', other: '其他' };

async function validateBooking(args: Json, ledgerId: string, context: Context): Promise<void> {
  const facts = await context.reader.ledgerFacts(ledgerId);
  if (facts?.ledger.startsOn == null) fail('这个账本没有行程');
  const booking = object(args.booking);
  if (optionalString(booking, 'startDate') === undefined) fail('预订要有日期');
  const { kind, title } = validatePlanItem(booking, facts!.ledger);
  for (const key of ['timeZone', 'endTimeZone']) optionalString(booking, key);
  if (booking.endPlace !== undefined && booking.endPlace !== null) string(object(booking.endPlace), 'name');
  const confirmation = trimSwift(optionalString(booking, 'confirmation') ?? '', 'whitespacesAndNewlines');
  const plans = facts!.plans ?? [];
  const target = optionalString(args, 'plan');
  const date = optionalString(args, 'plan_date');
  if (target === undefined) {
    if (date !== undefined) malformed();
    if (findPlan(plans, title, undefined).length) fail(`「${title}」已经在行程里，请用 plan 指明要更新哪一条`);
  } else {
    const name = trimSwift(target, 'whitespacesAndNewlines');
    const matches = findPlan(plans, name, date).filter(plan => plan.canceledAt == null);
    if (!matches.length) planNotFound(name, plans.filter(plan => plan.canceledAt == null));
    if (matches.length > 1) fail(`有 ${matches.length} 个「${name}」，请用 plan_date 写明是哪一天的`);
    const plan = matches[0];
    if (plan.kind !== kind) fail(`「${name}」是${KIND_NAMES[plan.kind as string]}，预订是${KIND_NAMES[kind]}`);
    if (confirmation && trimSwift((plan.confirmation as string | null) ?? '', 'whitespacesAndNewlines') === confirmation) fail('这个预订已经在行程里');
  }
  if (args.payment !== undefined && args.payment !== null) await validateExpense(object(args.payment), ledgerId, context);
}

function validatePlanChanges(args: Json, facts: LedgerFacts | null): void {
  const changes = Array.isArray(args.changes) ? args.changes.map(object) : malformed();
  if (changes.length < 1 || changes.length > 8) fail('一张改行程卡片放 1 到 8 处改动');
  const plans = facts?.plans ?? [];
  const start = facts?.ledger.startsOn as string | null | undefined;
  const end = facts?.ledger.endsOn as string | null | undefined;
  const seen = new Set<string>();
  for (const change of changes) {
    const title = trimSwift(string(change, 'plan'), 'whitespacesAndNewlines');
    const action = string(change, 'action');
    if (!PLAN_CHANGE_ACTIONS.includes(action)) fail(`改动类型无效：${action}`);
    const date = optionalString(change, 'date');
    if (date !== undefined && !isLedgerDay(date)) fail(`日期无效：${date}`);
    const matches = findPlan(plans, title, date).filter(plan => (plan.canceledAt != null) === (action === 'restore'));
    if (!matches.length) {
      if (action === 'restore') fail(`没有已取消的行程「${title}」`);
      planNotFound(title, plans.filter(plan => plan.canceledAt == null));
    }
    if (matches.length > 1) fail(`有 ${matches.length} 个「${title}」，请用 date 写明是哪一天的`);
    const plan = matches[0];
    if (seen.has(plan.id as string)) fail(`「${title}」在卡片里重复了`);
    seen.add(plan.id as string);
    if (action === 'edit_note') string(change, 'note');
    if (action === 'relocate' && !trimSwift(string(change, 'location'), 'whitespacesAndNewlines')) fail(`「${title}」的新地点不能为空`);
    if (action !== 'reschedule') continue;
    const fields = ['startDate', 'startTime', 'endDate', 'endTime'].map(field => optionalString(change, field));
    const [startDate, startTime, endDate, endTime] = fields;
    if (fields.every(value => value === undefined)) fail(`「${title}」没有写改到什么时候`);
    for (const day of [startDate, endDate]) if (day !== undefined && !isLedgerDay(day)) fail(`日期无效：${day}`);
    for (const time of [startTime, endTime]) if (time !== undefined && !TIME.test(time)) fail(`时刻无效：${time}`);
    const newStart = startDate ?? (plan.startDate as string | null);
    if (newStart == null && (startTime !== undefined || endTime !== undefined || endDate !== undefined)) fail(`「${title}」还没有日期，请写 startDate`);
    if (newStart != null && start != null && end != null && (newStart < start || (endDate ?? newStart) > end)) {
      fail(`「${title}」不在行程日期 ${start} 至 ${end} 之内`);
    }
    if (endDate !== undefined && newStart != null && endDate < newStart) fail(`「${title}」结束早于开始`);
  }
}

export const CARD_TOOLS = new Set(['propose_expense', 'propose_repayment', 'propose_ledger', 'propose_plans', 'propose_plan_changes', 'propose_booking']);

export async function validateTool(name: string, args: unknown, context: Context): Promise<ToolOutcome> {
  const conversation = await context.reader.conversation(context.conversationId);
  if (!conversation) throw new Error('Agent message has an invalid format or order');
  const scope = conversation.scope as 'home' | 'ledger';
  const ledgerId = (conversation.ledgerId as string | null) ?? null;
  try {
    if (!CARD_TOOLS.has(name)) malformed();
    if (ledgerId && (await context.reader.ledger(ledgerId))?.archivedAt != null) {
      fail('This ledger is completed and read-only. Reopen it in the app before making changes.');
    }
    if (scope === 'home' && name === 'propose_ledger') {
      decodeLedgerProposal(args);
      return { kind: 'ledgerProposal', targetLedgerId: null };
    }
    if (scope === 'home' && name === 'propose_expense') {
      const target = await resolveLedger(context.reader, object(args));
      await validateExpense(object(args), target, context);
      return { kind: 'proposal', targetLedgerId: target };
    }
    if (scope === 'ledger' && name === 'propose_expense') {
      if (!ledgerId) malformed();
      await validateExpense(object(args), ledgerId!, context);
      return { kind: 'proposal', targetLedgerId: null };
    }
    if (scope === 'ledger' && name === 'propose_plans') {
      if (!ledgerId) malformed();
      validatePlans(object(args), await context.reader.ledgerFacts(ledgerId!));
      return { kind: 'planProposal', targetLedgerId: null };
    }
    if (scope === 'ledger' && name === 'propose_plan_changes') {
      if (!ledgerId) malformed();
      validatePlanChanges(object(args), await context.reader.ledgerFacts(ledgerId!));
      return { kind: 'planChanges', targetLedgerId: null };
    }
    if (scope === 'ledger' && name === 'propose_booking') {
      if (!ledgerId) malformed();
      await validateBooking(object(args), ledgerId!, context);
      return { kind: 'booking', targetLedgerId: null };
    }
    if (scope === 'ledger' && name === 'propose_repayment') {
      if (!ledgerId) malformed();
      const facts = await context.reader.ledgerFacts(ledgerId!);
      validateRepayment(object(args), (facts?.participants ?? []).filter(p => p.deletedAt == null));
      return { kind: 'repayment', targetLedgerId: null };
    }
    return malformed();
  } catch (error) {
    if (error instanceof ProposalFailure) return { error: error.message };
    throw error;
  }
}
