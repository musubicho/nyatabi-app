import type { ToolDefinition } from './types.ts';
import { text, names } from './schema.ts';
import { CATEGORY_IDS } from '../../ledger/context.ts';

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
    receipt_id: text('Receipt id copied exactly from <receipts>; omit for text entries.'),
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
For a readable receipt, create the card in the same turn instead of describing the receipt in text. Extract every identifiable item, tax, discount and the total actually paid. Flag unreadable digits. Use the current user as payer unless another payer is specified; ask if the current user is unknown. Subtotal, total, cash and change are not items. Use the price actually charged on each line; add a negative discount line only for a discount the line prices do not already include. Tax is never an item: put tax added on top of the prices in added_tax and tax already inside the prices in included_tax; sum several tax rates into one amount. Copy the payment method, card brand and last four digits when printed; never record cashback. Copy receipt_id from <receipts> and retain it through clarifications.
Payer is who paid; consumers are who shared. Paying alone does not imply treating. For a treat, retain the consumers and set treat.by; default payer to the treater unless specified otherwise. Use treat.for when covering particular people, item-level treat for particular items, and shares when multiple people cover others on the same line.
Resolve names and references from context. Clarify ambiguous item ownership before creating a card, including after a receipt arrives; an earlier assistant guess is not evidence. Explicitly named participants limit the split to those people. Shared items use the established meal participants.
Regular companions are the default participants. Past guests join only when explicitly included. Declare a new outsider in guests and select them separately as a consumer if they share; a payer can be a non-consumer. If a new person's status is unclear, ask whether they are a trip companion or joining only this meal. Guests stay out of later default splits and trip headcounts.
Use supplied place details. An inferred district belongs in area. Search for a missing address only when a branch or phone uniquely identifies the shop, and mention the search.
Use a category ID from the schema. For multi-day lodging or rentals, set ends_at. Record the currency actually paid; original_amount and original_currency hold a listed price in another currency.`;

const tripExpenseInstructions = `Link to a dated, active plan in <plans> when its time or place matches, including the relevant stay for lodging and the future activity for prepayments. Copy its title into plan and add plan_date for duplicate titles. Omit the link when uncertain. Booking confirmations use propose_booking.`;

export function proposeExpenseDefinition(trip = false): ToolDefinition {
  return {
    name: 'propose_expense',
  execution: 'either',
    label: "记账卡片",
    description: 'Create one pending expense card for one bill; use items for per-item splits and shares for exact amounts.',
    parameters: trip ? tripExpenseSchema : expenseSchema,
    instructions: trip ? `${expenseInstructions}\n${tripExpenseInstructions}` : expenseInstructions,
  };
}
