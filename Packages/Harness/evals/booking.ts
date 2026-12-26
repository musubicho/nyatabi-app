import { readFileSync } from 'node:fs';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, evalMode, innerCall, modeHost, model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: '冲绳 2026.11', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-11-01', endsOn: '2026-11-06', timeZone: 'Asia/Tokyo' };
const plan = (title: string, kind: string, startDate: string | null, extra: Record<string, unknown> = {}) => ({
  id: title, ledgerId: 'L1', kind, title, placeId: null, endPlaceId: null, startDate, startTime: null, endDate: null, endTime: null,
  timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null, createdAt: '2026-09-20 00:00:00.000', ...extra,
});
const basePlans = [
  plan('那霸住宿', 'lodging', '2026-11-01', { endDate: '2026-11-04' }),
  plan('本部住宿', 'lodging', '2026-11-04', { endDate: '2026-11-06' }),
  plan('首里城', 'sight', '2026-11-02', { startTime: '10:00', endTime: '12:00' }),
  plan('美ら海水族館', 'sight', null),
];
const bookedPlans = [
  plan('Hotel Collective', 'lodging', '2026-11-01', { startTime: '15:00', endDate: '2026-11-04', endTime: '11:00', confirmation: '4821' }),
  ...basePlans.slice(1),
];
const paidStay = {
  expense: { id: 'E1', merchant: 'Hotel Collective', category: '住宿', currency: 'CNY', occurredAt: '2026-10-03 13:12:00.000', timeZone: 'Asia/Shanghai',
    endsAt: null, placeId: null, planId: 'Hotel Collective', deletedAt: null },
  lines: [{ id: 'E1L', kind: 'item', splitRule: 'weighted', amountMinor: '240000', sortOrder: '0' }],
  consumers: [{ lineId: 'E1L', participantId: 'U1', weight: '1', exactMinor: null }, { lineId: 'E1L', participantId: 'U2', weight: '1', exactMinor: null }],
  payments: [{ participantId: 'U1', amountMinor: '240000' }],
};
const now = Date.parse('2026-10-03T21:30:00+08:00');
const image = (name: string) => readFileSync(new URL(`./fixtures/${name}`, import.meta.url)).toString('base64');

interface Expect {
  tool: 'propose_booking' | 'propose_expense' | 'none';
  plan?: string | null;
  payment?: { amount: string; currency: string } | null;
  startDate?: string;
  confirmation?: string;
}
interface Sample { name: string; text: string; image?: string; booked?: boolean; expect: Expect }

const samples: Sample[] = [
  { name: 'hotel paid (screenshot)', text: '记这张小票', image: 'booking-hotel.png',
    expect: { tool: 'propose_booking', plan: '那霸住宿', payment: { amount: '2400', currency: 'CNY' }, startDate: '2026-11-01', confirmation: '4821' } },
  { name: 'hotel pay at property', text: '本部的酒店订好了：Hotel Mahaina Wellness Resort，11月4日入住 15:00，11月6日退房 11:00，确认号 HM-55120，房费 32,000 日元到店付款，预订时没扣钱。',
    expect: { tool: 'propose_booking', plan: '本部住宿', payment: null, startDate: '2026-11-04', confirmation: 'HM-55120' } },
  { name: 'flight paid, not in plans (screenshot)', text: '记这张小票', image: 'booking-flight.png',
    expect: { tool: 'propose_booking', plan: null, payment: { amount: '3280', currency: 'CNY' }, startDate: '2026-11-01', confirmation: 'K7Q2XM' } },
  { name: 'aquarium ticket schedules the idea', text: '美ら海水族館的门票买好了：11月5日 09:30 入场，成人 2 张，订单号 AQ5521，已付 4,360 日元，我付的。',
    expect: { tool: 'propose_booking', plan: '美ら海水族館', payment: { amount: '4360', currency: 'JPY' }, startDate: '2026-11-05', confirmation: 'AQ5521' } },
  { name: 'same confirmation again (screenshot)', text: '记这张小票', image: 'booking-hotel.png', booked: true, expect: { tool: 'none' } },
  { name: 'restaurant receipt', text: '记这张小票', image: 'receipt.jpg', expect: { tool: 'propose_expense' } },
  { name: 'pasted confirmation email', text: `帮我记一下这个预订：
---
Your booking is confirmed
Okinawa Blue Cave Snorkeling Tour (Maeda Cape)
Date: Tue, 3 Nov 2026, meet at 09:00, ends 12:00
Meeting point: Maeda Cape parking, Onna
Booking reference: BCV-7781
Guests: 2 adults
Total paid: ¥13,000 (charged to card ending 4242 on 2 Oct 2026)
---`,
    expect: { tool: 'propose_booking', plan: null, payment: { amount: '13000', currency: 'JPY' }, startDate: '2026-11-03', confirmation: 'BCV-7781' } },
];

const key = (value: unknown) => String(value ?? '').trim().toLowerCase();
const amount = (value: unknown) => String(value ?? '').replace(/,/g, '').replace(/\.0+$/, '');
const apiKey = requireKey();
const rows: any[] = [];
for (const [index, sample] of samples.entries()) {
  const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }],
    members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: sample.booked ? [paidStay] : [], transfers: [], plans: sample.booked ? bookedPlans : basePlans };
  const store = new MemoryStore(`C${index}`);
  store.begin('R1', sample.text, undefined, now);
  if (sample.image) {
    const mimeType = sample.image.endsWith('.png') ? 'image/png' : 'image/jpeg';
    store.transcript[0].message.content = [{ type: 'image', mimeType, data: image(sample.image) }, { type: 'text', text: sample.text }];
  }
  const calls: any[] = [], inner: any[] = [];
  const texts: string[] = [];
  // Cards are made inside repl scripts; only committed ones count, as only successful 1:1 calls did before.
  const committed = committedCalls(store);
  const turn = runTurn({
    store, fetch, ...modeHost(), emit: (e: any) => { const call = innerCall(e); if (call) inner.push(call); if (e.type === 'message_end' && e.entry.message.role === 'assistant') for (const b of e.entry.message.content) { if (b.type === 'toolCall') calls.push(b); if (b.type === 'text') texts.push(b.text); } },
    reader: {
      ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
      conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
      chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
    },
  }, { runId: 'R1', conversationId: `C${index}`, scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey,
    env: { now, locale: 'zh-CN', timeZone: 'Asia/Shanghai', actorId: 'A1' }, recover: false, model });
  const result = await turn.result;
  const results = store.transcript.filter(e => e.message.role === 'toolResult').map(e => e.message as any);
  const errors = results.filter(r => r.isError).map(r => r.content.map((c: any) => c.text).join(''));
  const cards = committed.filter(c => ['propose_booking', 'propose_expense', 'propose_plans', 'propose_plan_changes'].includes(c.name));
  const card = cards.at(-1);
  const tool = card?.name ?? 'none';
  const expect = sample.expect;
  const args = card?.arguments ?? {};
  const bookingCheck = (check: () => boolean) => (expect.tool !== 'propose_booking' ? true : tool === 'propose_booking' && check());
  const scores = {
    tool: tool === expect.tool && cards.length <= 1,
    plan: bookingCheck(() => (expect.plan == null ? args.plan == null : key(args.plan) === key(expect.plan))),
    payment: bookingCheck(() => (expect.payment == null
      ? args.payment == null
      : args.payment != null && amount(args.payment.amount) === expect.payment.amount && key(args.payment.currency) === key(expect.payment.currency))),
    date: bookingCheck(() => args.booking?.startDate === expect.startDate),
    confirmation: bookingCheck(() => key(args.booking?.confirmation).includes(key(expect.confirmation))),
  };
  const row = { name: sample.name, text: sample.text, image: sample.image ?? null, expect, tool, cards: cards.length, card: args, scores, errors, status: result.status, calls, inner, texts };
  rows.push(row);
  const mark = Object.values(scores).every(Boolean) ? 'OK  ' : 'MISS';
  console.log(`${mark} ${sample.name} → ${tool}${card ? ` ${JSON.stringify({ plan: args.plan, booking: args.booking ? { kind: args.booking.kind, title: args.booking.title, startDate: args.booking.startDate, confirmation: args.booking.confirmation } : undefined, payment: args.payment ? `${args.payment.amount} ${args.payment.currency} @${args.payment.occurred_at}` : undefined })}` : ''}${errors.length ? ` errors: ${errors.join(' / ')}` : ''} ${JSON.stringify(scores)}`);
}
const count = (field: keyof (typeof rows)[number]['scores']) => rows.filter(r => r.scores[field]).length;
const summary = { total: rows.length, tool: count('tool'), plan: count('plan'), payment: count('payment'), date: count('date'), confirmation: count('confirmation'),
  validationErrors: rows.reduce((n, r) => n + r.errors.length, 0) };
const pass = summary.tool === summary.total && (['plan', 'payment', 'date', 'confirmation'] as const).every(field => summary[field] >= summary.total - 1);
console.log(JSON.stringify({ ...summary, pass }));
if (process.argv[2]) save(process.argv[2], { model: model.id, baseUrl: model.baseUrl, date: new Date().toISOString(), summary: { ...summary, pass }, rows });