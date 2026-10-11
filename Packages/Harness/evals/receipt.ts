import { readFileSync } from 'node:fs';
import { entry, readReceipt } from './receiptEntry.ts';
import { model, save } from './support.ts';

const ledger = { id: 'L1', name: '京都 2026', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-09-28', endsOn: '2026-10-03', timeZone: 'Asia/Tokyo' };
const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }],
  members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: [] };
const { result, calls, texts, card } = await readReceipt({
  facts, text: '记这张小票', now: Date.now(), locale: process.env.LOCALE,
  images: [{ mimeType: 'image/jpeg', data: readFileSync(new URL('./fixtures/receipt.jpg', import.meta.url)).toString('base64') }],
  usage: r => console.error('usage', r.kind, JSON.stringify(r.request), 'searches', r.searches),
});
console.log(JSON.stringify(result));
for (const c of calls) console.log(c.name, JSON.stringify(c.arguments, null, 1));
console.log(texts.join('\n---\n'));
if (process.argv[2]) save(process.argv[2], { model: model.id, entry, date: new Date().toISOString(), result, calls, card, texts });
