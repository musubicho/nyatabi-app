import { readFileSync } from 'node:fs';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: '京都 2026', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-09-20', endsOn: '2026-09-26', timeZone: 'Asia/Tokyo' };
const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }],
  members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: [] };

type Expected = { image: string; amount: string; addedTax?: string; includedTax?: string; method: string; network?: string; last4?: string };
const samples: Expected[] = [
  { image: 'receipt-tax-added.png', amount: '2750', addedTax: '250', method: 'card', network: 'visa', last4: '1234' },
  { image: 'receipt-tax-included.png', amount: '606', includedTax: '48', method: 'card', network: 'jcb', last4: '8812' },
  { image: 'receipt-tax-cash.png', amount: '1960', includedTax: '178', method: 'cash' },
];
const runs = Number(process.env.RUNS ?? 1);

const minor = (value: unknown) => (value === undefined || value === null ? undefined : String(Number(String(value).replace(/,/g, ''))));

async function run(sample: Expected) {
  const store = new MemoryStore('C1');
  store.begin('R1', '记这张小票', undefined, Date.now());
  store.transcript[0].message.content = [
    { type: 'image', mimeType: 'image/png', data: readFileSync(new URL(`./fixtures/${sample.image}`, import.meta.url)).toString('base64') },
    { type: 'text', text: '记这张小票' },
  ];
  const calls: any[] = [];
  const turn = runTurn({
    store, fetch, emit: (e: any) => { if (e.type === 'message_end' && e.entry.message.role === 'assistant') for (const b of e.entry.message.content) if (b.type === 'toolCall') calls.push(b); },
    usage: () => {},
    reader: {
      ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
      conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
      pendingReceiptIds: async () => ['4242'], receipt: async () => ({ expenseId: null }), referenceMessages: async () => [], proposalCards: async () => [],
    },
  }, { runId: 'R1', conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey: requireKey(),
    env: { now: Date.parse('2026-09-24T20:00:00+09:00'), locale: process.env.LOCALE ?? 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false,
    model });
  await turn.result;
  const card = calls.filter(c => c.name === 'propose_expense').at(-1)?.arguments ?? {};
  const items: any[] = card.items ?? [];
  const checks = {
    amount: minor(card.amount) === sample.amount,
    addedTax: minor(card.added_tax) === sample.addedTax,
    includedTax: minor(card.included_tax) === sample.includedTax,
    noTaxItem: !items.some(item => /税|tax/i.test(item.name)),
    method: card.payment_method === sample.method,
    card: card.card_network === sample.network && card.card_last4 === sample.last4,
  };
  return { image: sample.image, checks, pass: Object.values(checks).every(Boolean), card };
}

const results = [];
for (let i = 0; i < runs; i++) for (const sample of samples) {
  const result = await run(sample);
  results.push(result);
  console.log(result.pass ? 'PASS' : 'FAIL', result.image, JSON.stringify(result.checks));
  console.log(JSON.stringify(result.card));
}
const passed = results.filter(r => r.pass).length;
console.log(`model ${model.id}: ${passed}/${results.length} receipts fully correct`);
if (process.argv[2]) save(process.argv[2], { model: model.id, date: new Date().toISOString(), runs, results });
