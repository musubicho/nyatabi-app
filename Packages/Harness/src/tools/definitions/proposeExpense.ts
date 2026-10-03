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
          amount: text('Line amount, decimal string in the currency major unit.'),
          consumers: names('Members who share this item; omit to use the top-level consumers.'),
          name: text('Item name.'),
          quantity: { type: 'integer', minimum: 1, description: 'Quantity on this line; amount stays the line subtotal, not the unit price.' },
          treat: treatSchema,
        },
      },
    },
    amount: text('Total actually paid, decimal string in the currency major unit, e.g. "9700" or "12.50".'),
    category: { type: 'string', enum: CATEGORY_IDS, description: 'Category id; prefer the ones listed first in <categories>.' },
    consumers: names('People who split the whole bill or items without their own consumers; omit for regular companions only. Guests must be selected explicitly here, in item consumers, or in shares.'),
    guests: names('Guest names to create or reuse for this bill. List new guest names here before using them in payer or consumers. This list does not select consumers; guests who share must also appear in consumers, item consumers or shares. Never infer guest status without clarifying participation.'),
    currency: text('ISO 4217 currency actually paid, e.g. JPY, CNY, USD.'),
    ends_at: text('End time yyyy-MM-ddTHH:mm for multi-day expenses such as lodging or car rental; omit otherwise.'),
    merchant: text('Merchant or what the money was for.'),
    note: text('Note.'),
    occurred_at: text('Local time yyyy-MM-ddTHH:mm; omit for now.'),
    original_amount: text('Listed price when the paid currency differs from the listed currency; amount and currency stay what was paid.'),
    original_currency: text('ISO 4217 code of the listed price; set together with original_amount.'),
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

const expenseInstructions = `Creates one pending expense card; nothing is recorded until the user confirms it, so never say it is recorded before that. One bill gets one card.
Put line items in items and the total in amount. Ask when the amount is unclear. Without a currency, use the ledger's default currency.
Text entry without a payer: ask who paid. Receipts: extract merchant, time, items, tax and the total actually paid, and point out digits you cannot read. If the receipt names no payer and the user says nothing else, use the current user from <overview> as payer without asking; ask only when the current user is unknown. With nobody named, the regular companions in <members> split it; past guests do not.
For receipts, list every identifiable item in items, even when everything is split evenly; never record only the total or use top-level shares instead of items. Subtotal, total, cash received and change are not items. Keep printed discounts as negative items; never add tax to tax-inclusive prices. Record in the currency actually paid even when the ledger has no exchange rate for it; never ask the user to convert.
When recording a receipt listed in <receipts>, copy its id into receipt_id, and keep that receipt_id after the user clarifies the split. With no split instructions, split evenly and create the card directly.
Payer and consumers are different: "我买单" or "我先付" only sets payer and never assigns all items to the payer.
Treating is different from paying. When someone treats ("my treat", "X is treating", "this one is on X"), set treat.by to them and keep everyone at the meal in consumers; payer stays whoever actually paid, which is the treater unless the user says otherwise. Covering someone ("I'll cover X's share") is treat with for listing only those people. A treat that covers only some items goes on those items. Use shares instead when two people each cover someone on the same line.
"鸡腿我的、可乐小林的、汤一起" means the current user has the chicken, 小林 the cola, and everyone at this meal shares the soup. "我和小林" limits this expense to those two; never add other ledger members.
Resolve "我", clear nicknames and earlier references from the context. When "他的" or "另一个人" could mean more than one member, ask which member; never guess from member order, names or gender, and never say someone bears an item before it is clear. Your own unconfirmed guesses are not evidence; while it stays unclear, create no card, even after a receipt arrives. If item ownership matters but the reference is unclear, ask; never default to the payer.
With no split instructions at all, split evenly among the known participants of this expense, or among the regular companions in <members> when none were named, and say so in the reply and the card; never ask only to confirm an even split. When there are split instructions but key ownership is missing, clarify first.
<guests> lists past guests, not regular companions: include them only when the user names them or clearly includes them in this meal. For a new person explicitly described as a guest or someone outside the trip, put their name in guests on this expense card; do not create a separate member card.
If an unknown name's status is unclear, ask ‘Is NAME a companion on this trip, or only joining this meal?’ in the user's language, using their actual name. Present these two choices directly; just asking whether they are new does not distinguish them. Do not suggest aliases of existing members without evidence. Create no card until clear.
Never turn a companion into a guest or invent a guest from a merchant or receipt. "大家" means the regular companions unless this meal's participants were explicitly established, then use that meal's people. Set top-level consumers to the known people at this meal when shared items use them. Adding a payer never implies they consume anything. Guests are excluded from future default splits, lodging, transport headcounts and invitations; mention a new guest briefly, without claiming they have been added before confirmation.
Take branch, address and phone from the input only. Do not search the web to fill in an address; with only a shop name, fill name and any area you are sure of. Only when a branch name or phone on the receipt identifies exactly one shop but the address is missing may you search for the address, and then say in the reply that you found it by searching. Put an inferred area in area, never in branch.
Prefer the categories listed in <overview>; do not create synonyms. When none fits, create a short one in the same language as the existing categories.
Use ends_at for lodging or rentals that span days. When the payment currency differs from the listed price (e.g. Alipay charged CNY for a JPY price), amount and currency are what was paid and original_amount and original_currency the listed price.`;

const tripExpenseInstructions = `In a trip, set plan to the plan in <plans> this expense belongs to, copying its title exactly:
- the plan whose date and time window contain occurred_at, or whose place matches the merchant or place;
- for a stay, the lodging plan covering that night;
- for prepaid flights, hotels, tickets or tours, the plan they pay for, even when paid on another day.
Only dated plans that are not canceled. Add plan_date only when two plans share the title. Leave plan out when unsure or nothing fits; never add a plan just for an expense.
Booking confirmations go to propose_booking.`;

export function proposeExpenseDefinition(trip = false): ToolDefinition {
  return {
    name: 'propose_expense',
    label: "记账卡片",
    description: 'Create one pending expense card for one bill; use items for per-item splits and shares for exact amounts.',
    parameters: trip ? tripExpenseSchema : expenseSchema,
    instructions: trip ? `${expenseInstructions}\n${tripExpenseInstructions}` : expenseInstructions,
  };
}
