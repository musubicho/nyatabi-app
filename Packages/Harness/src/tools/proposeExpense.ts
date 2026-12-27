import type { ToolDefinition } from './support/types.ts';
import { PLACE_REF_NOTE, withPlaceRef } from './support/turnPlaces.ts';
import { text, names } from './support/schema.ts';
import { CATEGORY_IDS } from '../ledger/context.ts';
import { caseInsensitiveEqual, graphemeCount, trimSwift } from '../foundation.ts';
import { isGuest } from '../ledger/facts.ts';
import type { Env, LedgerFacts, LedgerReader, Row } from '../ports.ts';
import { parseExpenseDate } from './support/dates.ts';
import type { SceneTool, ValidationContext } from './support/sceneTool.ts';
import { type Json, type Treat, asString, code, fail, findPlan, invalidAmount, invalidCurrency, invalidDate, invalidTreat, malformed, object, optionalArray, optionalInteger, optionalString, optionalTreat, parseMinor, planNotFound, resolver, string } from './support/parse.ts';

export const treatSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['by'],
  description: 'Someone treats: by bears the shares of everyone in for, all among the people sharing this line.',
  properties: {
    by: text('Who treats; may differ from payer.'),
    for: names('Who is treated; omit for everyone else sharing this line.'),
  },
};

export const expenseSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['merchant', 'amount', 'currency', 'payer'],
  properties: {
    items: {
      type: 'array',
      minItems: 1,
      description: 'Line items, summing to amount; omit for a single item.',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['name', 'amount'],
        properties: {
          amount: text('Line subtotal, decimal string; "0" for free items and gifts.'),
          consumers: names('Who shares this item; omit for the bill consumers.'),
          name: text('Item name.'),
          quantity: { type: 'integer', minimum: 1, description: 'Quantity; amount stays the line subtotal.' },
          treat: treatSchema,
        },
      },
    },
    added_tax: text('Tax printed as added on top of the prices (外税), decimal string; items plus added_tax equal amount.'),
    amount: text('Total actually paid, decimal string in the major unit, e.g. "9700", "12.50".'),
    card_last4: text('Card last four digits, when printed.'),
    card_network: { type: 'string', enum: ['visa', 'mastercard', 'amex', 'jcb', 'unionpay'], description: 'Card brand, when printed.' },
    category: { type: 'string', enum: CATEGORY_IDS, description: 'Prefer the ones listed first in <categories>.' },
    consumers: names('Who shares the bill and, by default, its items; omit for the regular companions.'),
    guests: names('Guest names to create or reuse; add them to consumers or shares separately.'),
    currency: text('ISO 4217 code actually paid.'),
    ends_at: text('End yyyy-MM-ddTHH:mm for multi-day lodging or rentals.'),
    merchant: text('Merchant or what the money was for.'),
    included_tax: text('Tax printed as included in the prices (内税), decimal string; informational, never added.'),
    note: text('Note.'),
    occurred_at: text('Local yyyy-MM-ddTHH:mm; omit for now.'),
    original_amount: text('Listed price in another currency; amount and currency stay what was paid.'),
    original_currency: text('ISO 4217 code of original_amount.'),
    payment_method: { type: 'string', enum: ['cash', 'card', 'alipay', 'wechat'], description: 'When the receipt shows it.' },
    payer: text('Who paid: a participant or a guest in guests.'),
    place: {
      type: 'object',
      additionalProperties: false,
      required: ['name'],
      description: 'Where the money was spent.',
      properties: {
        address: text('Address with postal code.'),
        area: text('City or district, e.g. "京都 下京区".'),
        branch: text('Branch name, e.g. "京都四条河原町店".'),
        name: text('Shop name without the branch.'),
        phone: text('Phone number.'),
      },
    },
    treat: treatSchema,
    shares: {
      type: 'array',
      minItems: 1,
      description: 'Exact amount per member for an uneven split, summing to amount; not with items, consumers or treat.',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['member', 'amount'],
        properties: {
          amount: text('What this member bears, decimal string.'),
          member: text('Member name.'),
        },
      },
    },
  },
};

export const tripExpenseSchema = {
  ...expenseSchema,
  properties: {
    ...expenseSchema.properties,
    plan: text('Title of the plan in <plans> it belongs to; omit when unsure.'),
    plan_date: text('Start date yyyy-MM-dd of that plan; only when two plans share the title.'),
  },
};

const expenseInstructions = `One card per bill. In a text entry, ask for an unclear amount or a missing payer. Default to the ledger currency and an even split among the named people, or the regular companions when nobody is named; mention the split briefly.
For a readable receipt, create the card in the same turn rather than describing it. Take every identifiable item, discount and the total actually paid; flag unreadable digits. Subtotal, total, cash and change are not items. Use each line's charged price; add a negative discount line only for a discount the prices do not already include. Tax is never an item: added_tax or included_tax, several rates summed. Copy payment method, card brand and last four digits when printed; never record cashback.
Payer is who paid (the current user unless stated; ask if unknown); consumers are who shared. Paying alone is not treating. For a treat keep the consumers and set treat.by, with the treater as payer unless stated; treat.for covers particular people, item treat particular items, shares several people covering others on one line.
Resolve names from context. Ask about unclear item ownership before the card, also after a receipt arrives; an earlier guess of yours is not evidence. Named people limit the split; shared items use the meal's established participants.
Regular companions are the default participants; past guests join only when named. Declare a new outsider in guests and add them to consumers if they share; a payer need not consume. If a new person may be a companion or only joining this meal, ask. Guests stay out of later default splits and headcounts.
Use supplied place details; an inferred district goes in area. ${PLACE_REF_NOTE} Search for a missing address only when a branch or phone identifies the shop uniquely, and say so.`;

const tripExpenseInstructions = `Link a dated, active plan in <plans> when its place matches or the time falls in its day and hours (a 10:00 coffee during a 09:00–12:00 aquarium visit belongs to the visit), including the stay for lodging and the future activity for prepayments; plan_date for duplicate titles; omit the link when unsure. Booking confirmations use propose_booking.`;

export function proposeExpenseDefinition(trip = false): ToolDefinition {
  return {
    name: 'propose_expense',
  execution: 'either',
    label: "记账卡片",
    description: 'Create one pending expense card for one bill; use items for per-item splits and shares for exact amounts.',
    parameters: withPlaceRef(trip ? tripExpenseSchema : expenseSchema),
    instructions: trip ? `${expenseInstructions}\n${tripExpenseInstructions}` : expenseInstructions,
  };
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

export async function decodeReceiptExpense(args: unknown, ledgerId: string, context: ValidationContext): Promise<Json> {
  const proposal = object(args);
  await validateExpense(proposal, ledgerId, context);
  return proposal;
}

export async function validateExpense(args: Json, ledgerId: string, context: ValidationContext): Promise<void> {
  const facts = await context.reader.ledgerFacts(ledgerId);
  if (facts?.ledger.archivedAt != null) fail('This ledger is completed and read-only. Reopen it in the app before making changes.');
  checkExpense(args, facts, (facts?.participants ?? []).filter(p => p.deletedAt == null), context.env);
}

/** One expense against a member list: a ledger's participants, or the people of a ledger an import card will create (facts null). */
export function checkExpense(args: Json, facts: LedgerFacts | null, ledgerParticipants: Row[], env: Env): void {
  const participants = [...ledgerParticipants];
  const proposal = object(args);
  string(proposal, 'merchant');
  const amount = string(proposal, 'amount');
  const currency = string(proposal, 'currency');
  const payer = string(proposal, 'payer');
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
  const parse = (raw: string) => parseExpenseDate(raw, env.timeZone) ?? invalidDate(raw);
  const occurred = occurredAt !== undefined ? parse(occurredAt) : env.now;
  const ends = endsAt !== undefined ? parse(endsAt) : undefined;
  if (ends !== undefined && ends < occurred) invalidDate(endsAt!);
  if (originalAmount !== undefined) {
    const originalCode = code(originalCurrency ?? '');
    if (graphemeCount(originalCode) !== 3 || originalCode === currencyCode) invalidCurrency(originalCurrency ?? '');
    minorUnits(originalAmount, originalCode);
  }
}

export async function resolveLedger(reader: LedgerReader, args: Json): Promise<string> {
  const target = object(args).ledger;
  if (typeof target !== 'string') malformed();
  const name = trimSwift(target as string, 'whitespacesAndNewlines');
  if (!name) malformed();
  const key = name.toLowerCase();
  const matches = (await reader.activeLedgers()).filter(l => trimSwift(l.name as string, 'whitespacesAndNewlines').toLowerCase() === key);
  if (!matches.length) fail(`No ongoing ledger is named "${name}"; use a name from <home>, or ask the user which ledger.`);
  if (matches.length > 1) fail(`Several ongoing ledgers are named "${name}"; ask the user which one.`);
  return matches[0].id as string;
}

export const proposeExpenseTool: SceneTool = {
  definition: proposeExpenseDefinition(),
  readOnly: false,
  drafts: true,
  async card(args, context) {
    if (context.scope === 'home') {
      const target = await resolveLedger(context.reader, object(args));
      await validateExpense(object(args), target, context);
      return { kind: 'proposal', targetLedgerId: target };
    }
    if (context.scope !== 'ledger') return malformed();
    if (!context.ledgerId) malformed();
    await validateExpense(object(args), context.ledgerId!, context);
    return { kind: 'proposal', targetLedgerId: null };
  },
};
