import { currencyExponent } from '../format.ts';
import { caseInsensitiveEqual, graphemeCount, trimSwift } from '../foundation.ts';
import type { Env, LedgerReader, Row, ToolOutcome } from '../ports.ts';
import { isLedgerDay, parseExpenseDate } from './dates.ts';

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
    const match = participants.find(p => caseInsensitiveEqual(p.name as string, key));
    return match ? (match.id as string) : unknownMember(key);
  };
}

interface Context {
  reader: LedgerReader;
  env: Env;
  conversationId: string;
}

async function validateExpense(args: Json, ledgerId: string, context: Context): Promise<void> {
  const facts = await context.reader.ledgerFacts(ledgerId);
  const participants = (facts?.participants ?? []).filter(p => p.deletedAt == null);
  const proposal = object(args);
  string(proposal, 'merchant');
  const amount = string(proposal, 'amount');
  const currency = string(proposal, 'currency');
  const payer = string(proposal, 'payer');
  const receiptId = optionalString(proposal, 'receipt_id');
  const consumers = optionalArray(proposal, 'consumers', asString);
  const shares = optionalArray(proposal, 'shares', value => {
    const share = object(value);
    return { member: string(share, 'member'), amount: string(share, 'amount') };
  });
  const items = optionalArray(proposal, 'items', value => {
    const item = object(value);
    return { quantity: optionalInteger(item, 'quantity'), name: string(item, 'name'), amount: string(item, 'amount'),
             consumers: optionalArray(item, 'consumers', asString) };
  });
  const occurredAt = optionalString(proposal, 'occurred_at');
  const endsAt = optionalString(proposal, 'ends_at');
  const originalAmount = optionalString(proposal, 'original_amount');
  const originalCurrency = optionalString(proposal, 'original_currency');
  for (const key of ['category', 'note']) optionalString(proposal, key);
  if (proposal.place !== undefined && proposal.place !== null) {
    const place = object(proposal.place);
    string(place, 'name');
    for (const key of ['branch', 'address', 'phone', 'area']) optionalString(place, key);
  }

  if (receiptId !== undefined) {
    if (!/^[0-9]+$/.test(receiptId) || BigInt(receiptId) > 9223372036854775807n) malformed();
    const receipt = await context.reader.receipt(receiptId, context.conversationId, ledgerId);
    if (!receipt) malformed();
    if (receipt!.expenseId != null) fail('这张卡片已处理');
  }

  const currencyCode = code(currency);
  if (graphemeCount(currencyCode) !== 3) invalidCurrency(currency);
  const minorUnits = (text: string, unit = currencyCode) => parseMinor(text, unit) ?? invalidAmount(text);
  const minor = minorUnits(amount);
  const resolve = resolver(participants);
  resolve(payer);
  const consumerIds = (names: string[] | undefined) => {
    const ids: string[] = [];
    for (const id of (names?.length ? names : participants.map(p => p.name as string)).map(resolve)) if (!ids.includes(id)) ids.push(id);
    return ids;
  };
  if (items !== undefined) {
    if (!items.length) fail('账单项目不能为空');
    let total = 0n;
    for (const item of items) {
      if (!trimSwift(item.name, 'whitespacesAndNewlines')) fail('项目名称不能为空');
      if ((item.quantity ?? 1) <= 0) fail('商品数量必须大于零');
      const value = trimSwift(item.amount, 'whitespaces');
      const discount = value.startsWith('-');
      const magnitude = minorUnits(discount ? value.slice(1) : value);
      total += discount ? -magnitude : magnitude;
      consumerIds(item.consumers ?? consumers);
    }
    if (total !== minor) fail('项目金额合计与账单总额不符');
  } else if (shares !== undefined) {
    if (!shares.length) fail('账单项目不能为空');
    const seen = new Set<string>();
    let sum = 0n;
    for (const share of shares) {
      const id = resolve(share.member);
      if (seen.has(id)) fail('每人金额合计与账单总额不符，或成员重复');
      seen.add(id);
      sum += minorUnits(share.amount);
    }
    if (sum !== minor) fail('每人金额合计与账单总额不符，或成员重复');
  } else {
    consumerIds(consumers);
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
  return { ...raw, name, myName, cover, members };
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

export const CARD_TOOLS = new Set(['propose_expense', 'propose_repayment', 'propose_ledger']);

export async function validateTool(name: string, args: unknown, context: Context): Promise<ToolOutcome> {
  const conversation = await context.reader.conversation(context.conversationId);
  if (!conversation) throw new Error('Agent 消息格式或顺序无效');
  const scope = conversation.scope as 'home' | 'ledger';
  const ledgerId = (conversation.ledgerId as string | null) ?? null;
  try {
    if (!CARD_TOOLS.has(name)) malformed();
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
