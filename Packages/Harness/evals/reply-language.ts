import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: 'Okinawa 2027', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo' };
const plan = (title: string, startDate: string, startTime: string | null = null) => ({ id: title, ledgerId: 'L1', kind: 'sight', title, placeId: null, endPlaceId: null,
  startDate, startTime, endDate: null, endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null, createdAt: '2026-10-01 00:00:00.000' });
const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: 'Ming', deletedAt: null }, { id: 'U2', name: 'Zhou', deletedAt: null }],
  members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [],
  plans: [plan('Churaumi Aquarium', '2027-01-10', '13:00'), plan('Kouri Island', '2027-01-11')] };
const now = Date.parse('2027-01-10T08:30:00+09:00');
const messages = ['午饭 35', '这趟还有什么推荐的？', 'How much have we spent so far?'];
const locales = ['en-US', 'ja-JP'];

const kana = /[぀-ヿ]/;
const cjk = /[぀-ヿ㐀-鿿]/g;
const passes = (locale: string, text: string) => {
  if (!text.trim()) return false;
  if (locale.startsWith('ja')) return kana.test(text);
  return (text.match(cjk)?.length ?? 0) / text.length < 0.05;
};

const rows = [];
for (const locale of locales) {
  for (const [index, message] of messages.entries()) {
    const store = new MemoryStore(`C${index}`);
    store.begin(`R${index}`, message, undefined, now);
    const texts: string[] = [];
    const turn = runTurn({
      store, fetch,
      emit: (e: any) => { if (e.type === 'message_end' && e.entry.message.role === 'assistant') for (const b of e.entry.message.content) if (b.type === 'text') texts.push(b.text); },
      reader: {
        ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: 'Ming' }),
        conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
        pendingReceiptIds: async () => [], receipt: async () => null, chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
      },
    }, { runId: `R${index}`, conversationId: `C${index}`, scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey: requireKey(),
      env: { now, locale, timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false, model });
    await turn.result;
    const text = texts.join('\n');
    const pass = passes(locale, text);
    rows.push({ locale, message, pass, text });
    console.log(`${pass ? '✔' : '✘'} ${locale} ${message}\n${text}\n`);
  }
}
const passed = rows.filter(row => row.pass).length;
console.log(`reply language: ${passed}/${rows.length}`);
if (process.argv[2]) save(process.argv[2], { model: model.id, date: new Date().toISOString(), passed, total: rows.length, rows });
