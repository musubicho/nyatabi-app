import { readFileSync } from 'node:fs';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: '京都 2026', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-09-20', endsOn: '2026-09-26', timeZone: 'Asia/Tokyo' };
const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }],
  members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: [] };

type Expected = { image: string; currency: string; amount: number; tax: number; method: string; network?: string; last4?: string; discount?: boolean };
const samples: Expected[] = [
  { image: 'receipt-tax-added.png', currency: 'JPY', amount: 2750, tax: 250, method: 'card', network: 'visa', last4: '1234' },
  { image: 'receipt-tax-included.png', currency: 'JPY', amount: 606, tax: 48, method: 'card', network: 'jcb', last4: '8812' },
  { image: 'receipt-tax-cash.png', currency: 'JPY', amount: 1960, tax: 178, method: 'cash' },
  { image: 'receipt-tax-per-item.png', currency: 'JPY', amount: 495, tax: 45, method: 'card', network: 'mastercard', last4: '5555' },
  { image: 'receipt-tax-free.png', currency: 'JPY', amount: 4200, tax: 0, method: 'cash' },
  { image: 'receipt-tax-discount.png', currency: 'JPY', amount: 540, tax: 40, method: 'cash', discount: true },
  { image: 'receipt-tax-us.png', currency: 'USD', amount: 10.34, tax: 0.84, method: 'card', network: 'visa', last4: '4242' },
  { image: 'receipt-tax-eu.png', currency: 'EUR', amount: 9.5, tax: 0.86, method: 'card', network: 'mastercard', last4: '1111' },
  { image: 'receipt-tax-alipay.png', currency: 'CNY', amount: 25.8, tax: 0, method: 'alipay' },
];
const only = process.env.ONLY?.split(',');
const runs = Number(process.env.RUNS ?? 1);

const num = (value: unknown) => (value === undefined || value === null ? 0 : Number(String(value).replace(/,/g, '')));
const same = (a: number, b: number) => Math.abs(a - b) < 0.005;

async function run(sample: Expected) {
  const store = new MemoryStore('C1');
  store.begin('R1', '记这张小票', undefined, Date.now());
  store.transcript[0].message.content = [
    { type: 'image', mimeType: 'image/png', data: readFileSync(new URL(`./fixtures/${sample.image}`, import.meta.url)).toString('base64') },
    { type: 'text', text: '记这张小票' },
  ];
  const calls: any[] = [];
  const texts: string[] = [];
  const turn = runTurn({
    store, fetch, emit: (e: any) => { if (e.type === 'message_end' && e.entry.message.role === 'assistant') for (const b of e.entry.message.content) { if (b.type === 'toolCall') calls.push(b); if (b.type === 'text') texts.push(b.text); } },
    usage: () => {},
    reader: {
      ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
      conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
      pendingReceiptIds: async () => ['4242'], receipt: async () => ({ expenseId: null }), chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
    },
  }, { runId: 'R1', conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey: requireKey(),
    env: { now: Date.parse('2026-09-24T20:00:00+09:00'), locale: process.env.LOCALE ?? 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false,
    model });
  await turn.result;
  const card = calls.filter(c => c.name === 'propose_expense').at(-1)?.arguments ?? {};
  const items: any[] = card.items ?? [];
  const itemSum = items.reduce((sum, item) => sum + num(item.amount), 0);
  const checks = {
    currency: String(card.currency ?? '').toUpperCase() === sample.currency,
    amount: same(num(card.amount), sample.amount),
    tax: same(num(card.added_tax) + num(card.included_tax), sample.tax),
    adds: !items.length || same(itemSum + num(card.added_tax), num(card.amount)),
    noTaxItem: !items.some(item => /税|tax|tva|vat/i.test(item.name)),
    discount: !sample.discount || items.some(item => num(item.amount) < 0),
    method: card.payment_method === sample.method,
    card: (card.card_network ?? undefined) === sample.network && (card.card_last4 ?? undefined) === sample.last4,
  };
  return { image: sample.image, checks, pass: Object.values(checks).every(Boolean), card, reply: texts.join('\n') };
}

const results = [];
for (let i = 0; i < runs; i++) for (const sample of samples.filter(s => !only || only.includes(s.image))) {
  const result = await run(sample);
  results.push(result);
  console.log(result.pass ? 'PASS' : 'FAIL', result.image, JSON.stringify(result.checks));
  console.log(JSON.stringify(result.card));
  if (!result.pass) console.log('reply:', result.reply);
}
const passed = results.filter(r => r.pass).length;
console.log(`model ${model.id}: ${passed}/${results.length} receipts fully correct`);
if (process.argv[2]) save(process.argv[2], { model: model.id, date: new Date().toISOString(), runs, results });
