import assert from 'node:assert/strict';
import { withPlaceRef } from '../src/tools/support/turnPlaces.ts';
import { test } from 'node:test';

import { ledgerMiddleware } from '../src/context/middlewares.ts';
import type { Contribution, LedgerReader, ProposalCard, Row } from '../src/ports.ts';
import { chatFunctions, chatSystemPrompt } from '../src/scenes/index.ts';
import { bookingSchema } from '../src/tools/proposeBooking.ts';
import { planSchema } from '../src/tools/support/planSchema.ts';
import { validateTool } from './support/validateTool.ts';

const ledger: Row = {
  id: 'L1', name: '冲绳 2026', defaultCurrency: 'CNY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-11-01', endsOn: '2026-11-06', timeZone: 'Asia/Tokyo',
};
const plan = (fields: Row): Row => ({
  id: `${fields.title}${fields.startDate ?? ''}`, ledgerId: 'L1', kind: 'sight', placeId: null, endPlaceId: null, startDate: null, startTime: null,
  endDate: null, endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null,
  createdAt: '2026-09-30 00:00:00.000', ...fields,
});
const plans = [
  plan({ kind: 'lodging', title: '那霸住宿', startDate: '2026-11-01', endDate: '2026-11-04' }),
  plan({ kind: 'lodging', title: '本部住宿', startDate: '2026-11-04', endDate: '2026-11-06' }),
  plan({ title: '美ら海水族館' }),
  plan({ kind: 'lodging', title: 'Hotel Collective', startDate: '2026-11-01', endDate: '2026-11-04', confirmation: '4821', deletedAt: '2026-10-01 00:00:00.000' }),
  plan({ kind: 'flight', title: 'NH123', startDate: '2026-11-01', confirmation: 'ABC123' }),
  plan({ title: '首里城', startDate: '2026-11-02', canceledAt: '2026-10-01 00:00:00.000' }),
];

function reader(cards: ProposalCard[] = []): LedgerReader {
  return {
    ledgerFacts: async () => ({
      ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小雨', deletedAt: null }, { id: 'U2', name: '阿林', deletedAt: null }],
      members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans,
    }),
    activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => null,
    conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
    chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => cards,
  };
}

const env = { now: Date.parse('2026-10-03T21:30:00+08:00'), locale: 'zh-CN', timeZone: 'Asia/Shanghai', actorId: 'A1' };
const hotel = { kind: 'lodging', title: 'Hotel Collective', startDate: '2026-11-01', startTime: '15:00', endDate: '2026-11-04', endTime: '11:00',
  confirmation: '4821', place: { name: 'Hotel Collective', area: '那霸' } };
const payment = { merchant: 'Hotel Collective', amount: '2400', currency: 'CNY', payer: '小雨', occurred_at: '2026-10-03T21:12' };
const propose = (args: Record<string, unknown>) =>
  validateTool('propose_booking', args, { reader: reader(), env, conversationId: 'C1' });
const ok = { kind: 'booking', targetLedgerId: null };

test('a booking fills an unbooked stay, schedules an idea, or adds a new plan', async () => {
  assert.deepEqual(await propose({ plan: '那霸住宿', booking: hotel, payment }), ok);
  assert.deepEqual(await propose({ plan: '那霸住宿', booking: hotel }), ok);
  assert.deepEqual(await propose({ plan: '美ら海水族館', booking: { kind: 'sight', title: '美ら海水族館', startDate: '2026-11-05', startTime: '09:30' } }), ok);
  assert.deepEqual(await propose({ booking: { kind: 'flight', title: 'MM123', startDate: '2026-11-01', startTime: '08:00', confirmation: 'K7Q2' }, payment }), ok);
  assert.deepEqual(await propose({ plan: 'NH123', booking: { kind: 'flight', title: 'NH123', startDate: '2026-11-01', confirmation: 'XYZ999' } }), ok);
});

test('a booking needs a date, the same kind, a new confirmation number and a clear target', async () => {
  assert.deepEqual(await propose({ plan: '那霸住宿', booking: { ...hotel, startDate: undefined, startTime: undefined } }), { error: '预订要有日期' });
  assert.deepEqual(await propose({ plan: '那霸住宿', booking: { kind: 'flight', title: 'MM123', startDate: '2026-11-01' } }), { error: '「那霸住宿」是住宿，预订是航班' });
  assert.deepEqual(await propose({ plan: 'NH123', booking: { kind: 'flight', title: 'NH123', startDate: '2026-11-01', confirmation: ' ABC123 ' } }), { error: '这个预订已经在行程里' });
  assert.deepEqual(await propose({ booking: { ...hotel, title: '那霸住宿' } }), { error: '「那霸住宿」已经在行程里，请用 plan 指明要更新哪一条' });
  assert.deepEqual(await propose({ plan: '那霸住宿', booking: { ...hotel, endDate: '2026-11-08' } }), { error: '「Hotel Collective」不在行程日期 2026-11-01 至 2026-11-06 之内' });
  assert.deepEqual(await propose({ plan: '首里城', booking: { kind: 'sight', title: '首里城', startDate: '2026-11-02' } }), { error: '找不到行程「首里城」，plan 只写 <plans> 里日期后面的标题' });
  assert.deepEqual(await propose({ plan: 'Hotel Collective', booking: hotel }), { error: '找不到行程「Hotel Collective」，plan 只写 <plans> 里日期后面的标题' });
  assert.deepEqual(await propose({ plan: '11/4–11/6 本部住宿', booking: hotel }), { error: '找不到行程「11/4–11/6 本部住宿」，plan 只写 <plans> 里日期后面的标题「本部住宿」' });
  assert.deepEqual(await propose({ plan_date: '2026-11-01', booking: hotel }), { error: '卡片内容无法解析' });
});

test('the payment goes through the expense checks', async () => {
  assert.deepEqual(await propose({ plan: '那霸住宿', booking: hotel, payment: { ...payment, payer: '小周' } }), { error: '找不到成员「小周」' });
  assert.deepEqual(await propose({ plan: '那霸住宿', booking: hotel, payment: { ...payment, amount: 'abc' } }), { error: '金额无效：abc' });
  assert.deepEqual(await propose({ plan: '那霸住宿', booking: hotel, payment }), ok);
});

test('only trips get propose_booking, with the plan schema, the expense schema and the booking rules', () => {
  const tool = (kind: 'trip' | 'ledger') => chatFunctions(kind).find(t => t.definition.name === 'propose_booking')?.definition;
  assert.equal(tool('ledger'), undefined);
  assert.equal(tool('trip')!.label, '预订卡片');
  assert.deepEqual(tool('trip')!.parameters, bookingSchema);
  assert.deepEqual(bookingSchema.properties.booking, { ...withPlaceRef(planSchema), required: ['kind', 'title', 'startDate'], description: 'What the confirmation says.' });
  assert.ok(chatSystemPrompt('trip', false, true, false, false, 'classic').includes(tool('trip')!.instructions!));
  assert.doesNotMatch(chatSystemPrompt('ledger'), /propose_booking/);
});

test('booking cards say which plan they book and what was paid', async () => {
  const cards: ProposalCard[] = [
    { id: 'K1', kind: 'booking', targetLedgerName: null, state: null, payload: JSON.stringify({ plan: '那霸住宿', booking: hotel, payment }) },
    { id: 'K2', kind: 'booking', targetLedgerName: null, state: 'accepted', payload: JSON.stringify({ booking: { kind: 'flight', title: 'MM123', startDate: '2026-11-01' } }) },
  ];
  const scope = { kind: 'ledger' as const, ledgerId: 'L1', defaultTargetId: null };
  const sections = await ledgerMiddleware(reader(cards), env, scope, 'R1').collect({
    sessionId: 'S1', isNewSession: true, isAfterTools: false, conversationId: 'C1', userMessageId: 'M1', previousContributions: [], history: [],
  });
  const text = (sections.find((c: Contribution) => c.source === 'ledger-state:cards')!.content[0] as { text: string }).text;
  assert.equal(text, '<cards>\n- card K1 (booking, pending): 那霸住宿 booked, paid 2400 CNY\n- card K2 (booking, accepted): MM123 booked\n</cards>');
});

// payment's schema only names the propose_expense fields; the card checks them, so a field propose_expense lacks is refused.
test('a booking payment takes the propose_expense fields and refuses others', async () => {
  assert.deepEqual(await propose({ plan: '那霸住宿', booking: hotel, payment: { ...payment, items: [{ name: '房费', amount: '2400' }], place: { name: 'Hotel Collective', area: '那霸' } } }), ok);
  const refused = await propose({ plan: '那霸住宿', booking: hotel, payment: { ...payment, paid_by: '小雨' } }) as { error: string };
  assert.match(refused.error, /^payment takes the propose_expense fields: .*paid_by: not a field/);
  assert.match((await propose({ plan: '那霸住宿', booking: hotel, payment: { amount: '2400', currency: 'CNY', payer: '小雨' } }) as { error: string }).error, /merchant/);
});
