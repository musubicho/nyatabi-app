import type { ChatKind } from '../prompts/chat.ts';
import { referenceInstructions, referenceSchema } from './reference.ts';
import { CATEGORY_IDS } from '../ledger/context.ts';

export interface ToolDefinition {
  name: string;
  label: string;
  description: string;
  parameters: Record<string, unknown>;
  instructions?: string;
}

const text = (description: string) => ({ type: 'string', description });
const names = (description: string) => ({ type: 'array', description, items: { type: 'string' } });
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

export const repaymentSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['from', 'to', 'amount', 'currency'],
  properties: {
    amount: text('Amount, decimal string in the currency major unit.'),
    currency: text('ISO 4217 code, usually the settlement currency.'),
    from: text('Member who pays the money back.'),
    note: text('Note, e.g. "微信转账".'),
    to: text('Member who receives the money.'),
  },
};

const KINDS = ['flight', 'train', 'bus', 'lodging', 'meal', 'sight', 'other'];

const planPlaceSchema = (description: string) => ({
  type: 'object',
  additionalProperties: false,
  required: ['name'],
  description,
  properties: {
    name: text('Place name: hotel, restaurant, airport terminal.'),
    branch: text('Branch name, only as written in the input.'),
    address: text('Address, only as written in the input.'),
    area: text('City or district.'),
  },
});

export const planSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['kind', 'title'],
  properties: {
    kind: { type: 'string', enum: KINDS, description: 'Plan type.' },
    title: text('Flight or train number, hotel, restaurant or sight name.'),
    startDate: text('Start date yyyy-MM-dd; check-in date for lodging.'),
    startTime: text('Start time HH:mm, local time.'),
    endDate: text('End date yyyy-MM-dd; check-out date for lodging, arrival date for transport.'),
    endTime: text('End time HH:mm, local time.'),
    timeZone: text('IANA time zone of the start; omit when it equals the trip time zone.'),
    endTimeZone: text('IANA time zone of the end; omit when it equals the start.'),
    confirmation: text('Flight number, seat, booking number.'),
    note: text('Other details to keep.'),
    place: planPlaceSchema('Place; departure for transport.'),
    endPlace: planPlaceSchema('Arrival, for transport only.'),
  },
} as const;

export const plansSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['plans'],
  properties: {
    plans: {
      type: 'array',
      minItems: 1,
      maxItems: 8,
      description: 'Plans to add; a plan without a date is an idea.',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['kind', 'title'],
        properties: {
          kind: { type: 'string', enum: KINDS, description: 'Plan type.' },
          title: text('Sight, restaurant or hotel name, flight or train number.'),
          place: {
            type: 'object',
            additionalProperties: false,
            required: ['name'],
            description: 'Place, used to find it on the map.',
            properties: {
              name: text('Place name.'),
              area: text('City or district, e.g. "本部", "那霸".'),
            },
          },
          note: text('One line: reservation needed, last entry, closing days.'),
          startDate: text('Date yyyy-MM-dd; omit for an idea.'),
          startTime: text('Start time HH:mm, local time.'),
          endDate: text('End date yyyy-MM-dd when it spans days.'),
          endTime: text('End time HH:mm, local time.'),
        },
      },
    },
  },
} as const;

export const PLAN_CHANGE_ACTIONS = ['reschedule', 'cancel', 'restore', 'edit_note', 'relocate'];

export const planChangesSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['changes'],
  properties: {
    changes: {
      type: 'array',
      minItems: 1,
      maxItems: 8,
      description: 'Changes to existing plans, one per plan.',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['plan', 'action'],
        properties: {
          plan: text('Title of an existing plan, as written in <plans>.'),
          date: text('Current start date yyyy-MM-dd of that plan; only when two plans share the title.'),
          action: { type: 'string', enum: PLAN_CHANGE_ACTIONS, description: 'restore only applies to canceled plans.' },
          startDate: text('New start date yyyy-MM-dd (reschedule).'),
          startTime: text('New start time HH:mm, local time (reschedule).'),
          endDate: text('New end date yyyy-MM-dd (reschedule).'),
          endTime: text('New end time HH:mm, local time (reschedule).'),
          note: text('New note; an empty string clears it (edit_note).'),
          location: text('New place name (relocate).'),
        },
      },
    },
  },
} as const;

export const bookingSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['booking'],
  properties: {
    plan: text('Title of the plan in <plans> this booking fills; omit to add a new plan.'),
    plan_date: text('Start date yyyy-MM-dd of that plan; only when two plans share the title.'),
    booking: { ...planSchema, required: [...planSchema.required, 'startDate'], description: 'What the confirmation says.' },
    payment: { ...expenseSchema, description: 'Amount already charged; omit when unpaid or paid at the property.' },
  },
};

export const ledgerSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['name', 'currency', 'members'],
  properties: {
    cover: {
      type: 'string',
      enum: ['snow', 'camping', 'island', 'hotpot', 'cake', 'beer', 'apartment', 'couple', 'family', 'football', 'hongbao', 'cart', 'fuji', 'city', 'suitcase', 'notebook'],
      description: 'Cover that best fits the theme: fuji Japan; city sightseeing; island beach; snow skiing; camping hiking; suitcase other travel; hotpot dinners; cake birthday; beer parties; apartment roommates; couple; family; football sports team; hongbao gifts; cart group buying; notebook other.',
    },
    currency: text('ISO 4217 currency expenses are recorded in, e.g. JPY.'),
    endsOn: text('End date yyyy-MM-dd.'),
    members: names('Companions, not including the user.'),
    myName: text("The user's own name, only when <home> says it is unknown."),
    name: text('Ledger name, e.g. "冲绳 2026.10".'),
    note: text('One line: where, how, where to stay; used later when recording.'),
    settlementCurrency: text('ISO 4217 currency to settle in; omit when it equals currency.'),
    startsOn: text('Start date yyyy-MM-dd.'),
  },
};

export const proposeLedgerSchema = {
  ...ledgerSchema,
  properties: {
    ...ledgerSchema.properties,
    timeZone: text('IANA time zone of the destination, e.g. Asia/Tokyo.'),
    stays: {
      type: 'array',
      description: 'Where the user stays which nights; needs startsOn and endsOn.',
      items: {
        type: 'object',
        additionalProperties: false,
        required: ['area', 'checkIn', 'checkOut'],
        properties: {
          area: text('Area, e.g. "那霸", "恩纳".'),
          checkIn: text('Check-in date yyyy-MM-dd.'),
          checkOut: text('Check-out date yyyy-MM-dd.'),
        },
      },
    },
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

const repaymentInstructions = `Money one member pays another to settle up is a repayment, not an expense: create a pending repayment card. When suggesting how much to settle, say where the number comes from (the balances in <balances>).`;

const plansInstructions = `When the user asks where to go, what to eat or what else is nearby, search the web first when you can, then give 3 to 6 options with this tool instead of only listing them in text. Do not repeat plans already in <plans>. Put reservation needs, last entry times and closing days in note, and say in the reply that they came from a search.`;

const planChangesInstructions = `When the user wants to reschedule, cancel, restore, relocate or change the note of existing plans, put all the changes on one pending card with this tool; never say a change is made before the user confirms it. Name each plan by its title in <plans>, adding date only when two plans share a title. For reschedule give only the fields that change; a multi-day plan keeps its length when only the start date moves.`;

const bookingInstructions = `When the user shares a booking confirmation (hotel, flight, train, tour, ticket) as a screenshot or text, use this tool, not propose_expense or propose_plan_changes.
Set plan to the title in <plans> of the plan it books (an unbooked stay for those nights, a flight or an idea) so that plan is updated; omit plan only when nothing matches, and a new plan is added.
booking holds what the confirmation says: the booked name as title, dates and local times, confirmation number, address in place.
Add payment only when the confirmation shows an amount already charged; "pay at the property" or unpaid means no payment. payment.occurred_at is when it was paid, not the stay or travel date. Payer: the current user unless the confirmation or the user says otherwise.`;

const ledgerInstructions = `Use for a new trip or gathering. It creates a pending card; after the card appears, never say the ledger is created. members lists companions only, never the user. When <home> says the user's name is unknown, ask how to address them first and put the answer in myName. For a trip, set timeZone from the destination. Fill stays only when the user said which nights they stay where; never invent stays.`;

export const webSearchInstructions = `Use only for concrete facts that are not in the context or common knowledge: addresses, opening hours, prices, transport, weather, new places to go. Never search for existing plans, expenses, balances or schedules, or to suggest when to leave; answer those from the context.`;

export function toolDefinitions(kind: ChatKind, reference = true): ToolDefinition[] {
  const location: ToolDefinition = {
    name: 'get_current_location', label: '请求一次定位', description: 'Ask the phone to share its current location and nearby food places once, for this turn only.',
    parameters: { type: 'object', properties: {}, additionalProperties: false },
    instructions: 'Use when the user asks about places near them and no fresh location is available, or asks to refresh their location. The phone asks for one-time sharing when automatic sharing is off. Respect denied or unavailable results: do not ask again in this turn; ask for an area if needed. This does not turn on automatic sharing. Never request location for an unrelated task or when the user specified another search area.',
  };
  if (kind === 'home') {
    return [location, { name: 'propose_ledger', label: "新旅行卡片", description: 'Create a pending card for a new trip or gathering ledger.', parameters: proposeLedgerSchema, instructions: ledgerInstructions }];
  }
  const tools: ToolDefinition[] = [
    location,
    { name: 'propose_expense', label: "记账卡片", description: 'Create one pending expense card for one bill; use items for per-item splits and shares for exact amounts.', parameters: kind === 'trip' ? tripExpenseSchema : expenseSchema,
      instructions: kind === 'trip' ? `${expenseInstructions}\n${tripExpenseInstructions}` : expenseInstructions },
    { name: 'propose_repayment', label: "还款卡片", description: 'Create a pending card for a member paying another member back (not an expense).', parameters: repaymentSchema, instructions: repaymentInstructions },
  ];
  if (reference) {
    tools.push({ name: 'read_reference_conversation', label: "回看新旅行对话", description: 'Read earlier messages of the home-screen chat this ledger was created from.', parameters: referenceSchema, instructions: referenceInstructions });
  }
  if (kind === 'trip') {
    tools.push(
      { name: 'propose_plans', label: "行程卡片", description: 'Put 1 to 8 plans on one pending card; the user picks which to add. A plan without a date is an idea.', parameters: plansSchema, instructions: plansInstructions },
      { name: 'propose_plan_changes', label: "改行程卡片", description: 'Put 1 to 8 changes to existing plans on one pending card; the user picks which to apply.', parameters: planChangesSchema, instructions: planChangesInstructions },
      { name: 'propose_booking', label: "预订卡片", description: 'Create one pending card that fills or adds the plan a booking confirmation is for and records its prepayment.', parameters: bookingSchema, instructions: bookingInstructions },
    );
  }
  return tools;
}
