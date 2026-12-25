// Does a receipt read the same when the relay sends it as a DeepSeek Files API file_id instead of inline base64?
// Runs the real receipt flow (readReceipt, as receipt-tax.ts) and puts the relay's own payload functions on the wire:
// the image travels as the relay's placeholder, withFileImages rewrites it to a file reference, withFileBeta adds the beta header.
import { readFileSync } from 'node:fs';
import { fileImageData, withFileBeta, withFileImages } from '../../../Server/src/modules/agent/provider-file-payload.ts';
import { readReceipt } from './receiptEntry.ts';
import { model, requireKey, save } from './support.ts';

const key = requireKey();
const filesURL = `${model.baseUrl.replace(/\/anthropic\/?$/, '')}/files`;
const runs = Number(process.env.RUNS ?? 2);
const only = process.env.ONLY?.split(',');

const send = globalThis.fetch;
let fileRequests = 0;
// ModelRelay passes withFileImages to pi-ai as onPayload; applying it to the serialized body here is the same transform on the same params.
globalThis.fetch = async (input, init) => {
  const url = input instanceof Request ? input.url : String(input);
  if (typeof init?.body !== 'string' || !new URL(url).pathname.endsWith('/v1/messages')) return send(input, init);
  const body = JSON.stringify(await withFileImages(JSON.parse(init.body)));
  if (body.includes('"type":"file"')) fileRequests++;
  return withFileBeta(send)(input, { ...init, body });
};

const ledger = { id: 'L1', name: '京都 2026', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-09-20', endsOn: '2026-09-26', timeZone: 'Asia/Tokyo' };
const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }],
  members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: [] };

type Expected = { image: string; currency: string; amount: number; tax: number; method: string; network?: string; last4?: string };
const samples: Expected[] = [
  { image: 'receipt-tax-added.png', currency: 'JPY', amount: 2750, tax: 250, method: 'card', network: 'visa', last4: '1234' },
  { image: 'receipt-tax-included.png', currency: 'JPY', amount: 606, tax: 48, method: 'card', network: 'jcb', last4: '8812' },
  { image: 'receipt-tax-cash.png', currency: 'JPY', amount: 1960, tax: 178, method: 'cash' },
  { image: 'receipt-tax-per-item.png', currency: 'JPY', amount: 495, tax: 45, method: 'card', network: 'mastercard', last4: '5555' },
  { image: 'receipt-tax-free.png', currency: 'JPY', amount: 4200, tax: 0, method: 'cash' },
  { image: 'receipt-tax-discount.png', currency: 'JPY', amount: 540, tax: 40, method: 'cash' },
  { image: 'receipt-tax-us.png', currency: 'USD', amount: 10.34, tax: 0.84, method: 'card', network: 'visa', last4: '4242' },
  { image: 'receipt-tax-eu.png', currency: 'EUR', amount: 9.5, tax: 0.86, method: 'card', network: 'mastercard', last4: '1111' },
  { image: 'receipt-tax-alipay.png', currency: 'CNY', amount: 25.8, tax: 0, method: 'alipay' },
].filter(sample => !only || only.includes(sample.image));

const num = (value: unknown) => (value === undefined || value === null ? 0 : Number(String(value).replace(/,/g, '')));
const same = (a: number, b: number) => Math.abs(a - b) < 0.005;

// Uploaded the way ProviderFiles.upload does: OpenAI-style /files, purpose user_data, an expiry (one hour is enough for the eval).
async function upload(image: string, data: Buffer) {
  const form = new FormData();
  form.append('purpose', 'user_data');
  form.append('expires_after[anchor]', 'created_at');
  form.append('expires_after[seconds]', '3600');
  form.append('file', new Blob([new Uint8Array(data)], { type: 'image/png' }), image);
  const response = await send(filesURL, { method: 'POST', headers: { authorization: `Bearer ${key}` }, body: form });
  const body: any = await response.json().catch(() => null);
  if (!response.ok || typeof body?.id !== 'string') throw new Error(`upload ${image}: HTTP ${response.status}`);
  return body.id as string;
}

async function read(sample: Expected, arm: 'file' | 'base64', data: string) {
  const usage: any[] = [];
  const started = Date.now();
  const before = fileRequests;
  const { card = {} } = await readReceipt({
    facts, text: '记这张小票', now: Date.parse('2026-09-24T20:00:00+09:00'), images: [{ mimeType: 'image/png', data }],
    usage: ({ prompt: _, response: __, ...record }: any) => usage.push(record),
  });
  const checks = {
    currency: String(card.currency ?? '').toUpperCase() === sample.currency,
    amount: same(num(card.amount), sample.amount),
    tax: same(num(card.added_tax) + num(card.included_tax), sample.tax),
    method: card.payment_method === sample.method,
    card: (card.card_network ?? undefined) === sample.network && (card.card_last4 ?? undefined) === sample.last4,
  };
  return { image: sample.image, arm, checks, pass: Object.values(checks).every(Boolean), ms: Date.now() - started, fileRequests: fileRequests - before, usage, card };
}

const results = [];
const files: string[] = [];
try {
  for (const sample of samples) {
    const bytes = readFileSync(new URL(`./fixtures/${sample.image}`, import.meta.url));
    const id = await upload(sample.image, bytes);
    files.push(id);
    for (let i = 0; i < runs; i++) {
      for (const [arm, data] of [['file', fileImageData(id)], ['base64', bytes.toString('base64')]] as const) {
        const result = await read(sample, arm, data);
        results.push(result);
        console.log(result.pass ? 'PASS' : 'FAIL', arm.padEnd(6), sample.image, JSON.stringify(result.checks));
      }
    }
  }
} finally {
  for (const id of files) await send(`${filesURL}/${id}`, { method: 'DELETE', headers: { authorization: `Bearer ${key}` } }).catch(() => undefined);
}
for (const arm of ['file', 'base64']) {
  const rows = results.filter(result => result.arm === arm);
  const requests = rows.map(row => row.fileRequests);
  console.log(`${arm}: ${rows.filter(row => row.pass).length}/${rows.length} receipts fully correct; model requests carrying a file reference per read: ${Math.min(...requests)}–${Math.max(...requests)}`);
}
if (process.argv[2]) save(`${process.argv[2]}/raw.json`, { model: model.id, baseUrl: model.baseUrl, date: new Date().toISOString(), runs, results });
