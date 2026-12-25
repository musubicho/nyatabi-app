import type { ToolDefinition } from './support/types.ts';
import { PLACE_REF_NOTE, withPlaceRef } from './support/turnPlaces.ts';
import { text, names } from './support/schema.ts';
import { CATEGORY_IDS } from '../ledger/context.ts';
import { caseInsensitiveEqual, graphemeCount, trimSwift } from '../foundation.ts';
import { isGuest } from '../ledger/facts.ts';
import type { LedgerFacts, LedgerReader } from '../ports.ts';
import { parseExpenseDate } from './support/dates.ts';
import type { SceneTool, ValidationContext } from './support/sceneTool.ts';
import { type Json, type Treat, asString, code, fail, findPlan, invalidAmount, invalidCurrency, invalidDate, invalidTreat, malformed, object, optionalArray, optionalInteger, optionalString, optionalTreat, parseMinor, planNotFound, resolver, string } from './support/parse.ts';

const treatSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['by'],
  description: 'Someone treats: by bears the share of everyone in for. Both must be among the people sharing this line.',
  properties: {
    by: text('Person who treats; may differ from payer.'),
    for: names('People being treated; omit to treat everyone else sharing this line.'),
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
      description: 'Line items of this bill; item amounts must sum to amount. Omit for a single-item expense.',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['name', 'amount'],
        properties: {
          amount: text('Line amount, decimal string in the currency major unit; "0" for free items and gifts.'),
          consumers: names('Members who share this item; omit to use the top-level consumers.'),
          name: text('Item name.'),
          quantity: { type: 'integer', minimum: 1, description: 'Quantity on this line; amount stays the line subtotal, not the unit price.' },
          treat: treatSchema,
        },
      },
    },
    added_tax: text('Tax printed as added on top of the item prices (外税), decimal string; items plus added_tax must equal amount. Omit when prices include tax.'),
    amount: text('Total actually paid, decimal string in the currency major unit, e.g. "9700" or "12.50".'),
    card_last4: text('Last four digits of the card printed on the receipt; omit when not shown.'),
    card_network: { type: 'string', enum: ['visa', 'mastercard', 'amex', 'jcb', 'unionpay'], description: 'Card brand printed on the receipt; omit when not shown or another brand.' },
    category: { type: 'string', enum: CATEGORY_IDS, description: 'Category id; prefer the ones listed first in <categories>.' },
    consumers: names('People sharing the bill; default for items. Omit for regular companions.'),
    guests: names('Guest names to create or reuse; participation is selected separately in consumers or shares.'),
    currency: text('ISO 4217 currency actually paid, e.g. JPY, CNY, USD.'),
    ends_at: text('End time yyyy-MM-ddTHH:mm for multi-day expenses such as lodging or car rental; omit otherwise.'),
    merchant: text('Merchant or what the money was for.'),
    included_tax: text('Tax printed as already included in the prices (内税), decimal string; informational, never added to amount or items.'),
    note: text('Note.'),
    occurred_at: text('Local time yyyy-MM-ddTHH:mm; omit for now.'),
    original_amount: text('Listed price when the paid currency differs from the listed currency; amount and currency stay what was paid.'),
    original_currency: text('ISO 4217 code of the listed price; set together with original_amount.'),
    payment_method: { type: 'string', enum: ['cash', 'card', 'alipay', 'wechat'], description: 'How the bill was paid, when the receipt shows it.' },
    payer: text('Person who paid; must be an existing participant or a guest declared in guests.'),
    place: {
      type: 'object',
      additionalProperties: false,
      required: ['name'],
      description: 'Where the money was spent.',
      properties: {
        address: text('Address including postal code.'),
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
      description: 'Exact amount per member for an uneven split; must sum to amount. Mutually exclusive with items, consumers and treat.',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['member', 'amount'],
        properties: {
          amount: text('Amount this member bears, decimal string in the currency major unit.'),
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
    plan: text('Title of the plan in <plans> this expense belongs to; omit when unsure or none fits.'),
    plan_date: text('Start date yyyy-MM-dd of that plan; only when two plans share the title.'),
  },
};

const expenseInstructions = `Create one pending card per bill. Ask for an unclear amount or a missing payer in text entries. Default to the ledger currency and an even split among the named participants, or regular companions when nobody is named; mention that split briefly.
For a readable receipt, create the card in the same turn instead of describing the receipt in text. Extract every identifiable item, tax, discount and the total actually paid. Flag unreadable digits. Use the current user as payer unless another payer is specified; ask if the current user is unknown. Subtotal, total, cash and change are not items. Use the price actually charged on each line; add a negative discount line only for a discount the line prices do not already include. Tax is never an item: put tax added on top of the prices in added_tax and tax already inside the prices in included_tax; sum several tax rates into one amount. Copy the payment method, card brand and last four digits when printed; never record cashback.
Payer is who paid; consumers are who shared. Paying alone does not imply treating. For a treat, retain the consumers and set treat.by; default payer to the treater unless specified otherwise. Use treat.for when covering particular people, item-level treat for particular items, and shares when multiple people cover others on the same line.
Resolve names and references from context. Clarify ambiguous item ownership before creating a card, including after a receipt arrives; an earlier assistant guess is not evidence. Explicitly named participants limit the split to those people. Shared items use the established meal participants.
Regular companions are the default participants. Past guests join only when explicitly included. Declare a new outsider in guests and select them separately as a consumer if they share; a payer can be a non-consumer. If a new person's status is unclear, ask whether they are a trip companion or joining only this meal. Guests stay out of later default splits and trip headcounts.
Use supplied place details. ${PLACE_REF_NOTE} An inferred district belongs in area. Search for a missing address only when a branch or phone uniquely identifies the shop, and mention the search.
Use a category ID from the schema. For multi-day lodging or rentals, set ends_at. Record the currency actually paid; original_amount and original_currency hold a listed price in another currency.`;

const tripExpenseInstructions = `Link to a dated, active plan in <plans> when its time or place matches, including the relevant stay for lodging and the future activity for prepayments. Copy its title into plan and add plan_date for duplicate titles. Omit the link when uncertain. Booking confirmations use propose_booking.`;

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
  const participants = (facts?.participants ?? []).filter(p => p.deletedAt == null);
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

export const proposeExpenseTool: SceneTool = {
  definition: proposeExpenseDefinition(),
  readOnly: false,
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
