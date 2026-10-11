import { readFileSync } from 'node:fs';
import { readReceipt } from './receiptEntry.ts';
import { model, save } from './support.ts';

const ledger = { id: 'L1', name: '京都 2026', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-09-20', endsOn: '2026-09-26', timeZone: 'Asia/Tokyo' };
const facts = { ledger, exchangeRates: [], members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: [],
  participants: [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }, { id: 'U3', name: '小林', deletedAt: null }] };

type Sample = { name: string; image: string; form: Record<string, unknown>; amount: number; tax: number; method: string };
const samples: Sample[] = [
  { name: 'empty form', image: 'receipt-tax-added.png', form: { currency: 'JPY' }, amount: 2750, tax: 250, method: 'card' },
  { name: 'payer and consumers chosen', image: 'receipt-tax-added.png', form: { currency: 'JPY', payer: '小周', consumers: ['小周', '小林'] }, amount: 2750, tax: 250, method: 'card' },
  { name: 'note and category typed', image: 'receipt-tax-cash.png', form: { payer: '小林', category: 'alcohol', note: '二次会' }, amount: 1960, tax: 178, method: 'cash' },
  { name: 'guest and merchant typed', image: 'receipt-tax-included.png', form: { merchant: '便利店夜宵', payer: '小明', guests: ['阿雨'], consumers: ['小明', '阿雨'] }, amount: 606, tax: 48, method: 'card' },
  { name: 'per-member shares never invented', image: 'receipt-tax-us.png', form: { payer: '小周' }, amount: 10.34, tax: 0.84, method: 'card' },
];
const only = process.env.ONLY?.split(',');
const runs = Number(process.env.RUNS ?? 1);
const num = (value: unknown) => (value === undefined || value === null ? 0 : Number(String(value).replace(/,/g, '')));
const same = (a: number, b: number) => Math.abs(a - b) < 0.005;
const equal = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);

async function run(sample: Sample) {
  const { card = {}, texts, proposals } = await readReceipt({
    facts, text: '', form: sample.form, now: Date.parse('2026-09-24T20:00:00+09:00'), locale: process.env.LOCALE,
    images: [{ mimeType: 'image/png', data: readFileSync(new URL(`./fixtures/${sample.image}`, import.meta.url)).toString('base64') }],
  }, 'expense');
  const items: any[] = card.items ?? [];
  const entered = Object.keys(sample.form);
  const checks = {
    filled: proposals === 1,
    kept: entered.every(key => equal(card[key], sample.form[key])),
    payer: card.payer === (sample.form.payer ?? '小明'),
    noInventedSplit: ['consumers', 'guests', 'shares', 'treat'].every(key => entered.includes(key) || card[key] === undefined)
      && items.every(item => item.consumers === undefined && item.treat === undefined),
    amount: same(num(card.amount), sample.amount),
    tax: same(num(card.added_tax) + num(card.included_tax), sample.tax),
    itemized: items.length > 1 && same(items.reduce((sum, item) => sum + num(item.amount), 0) + num(card.added_tax), num(card.amount)),
    method: card.payment_method === sample.method,
  };
  return { name: sample.name, image: sample.image, form: sample.form, checks, pass: Object.values(checks).every(Boolean), card, reply: texts.join('\n') };
}

const results = [];
for (let i = 0; i < runs; i++) for (const sample of samples.filter(s => !only || only.includes(s.name))) {
  const result = await run(sample);
  results.push(result);
  console.log(result.pass ? 'PASS' : 'FAIL', result.name, JSON.stringify(result.checks));
  console.log(JSON.stringify(result.card));
  if (!result.pass) console.log('reply:', result.reply);
}
console.log(`model ${model.id}: ${results.filter(r => r.pass).length}/${results.length} forms fully correct`);
if (process.argv[2]) save(process.argv[2], { model: model.id, date: new Date().toISOString(), runs, results });
