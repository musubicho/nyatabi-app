import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo' };
const plan = (title: string, startDate: string, startTime: string | null = null) => ({ id: title, ledgerId: 'L1', kind: 'sight', title, placeId: null, endPlaceId: null,
  startDate, startTime, endDate: null, endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null, createdAt: '2026-10-01 00:00:00.000' });
const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }],
  members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [],
  plans: [plan('美ら海水族馆', '2027-01-10', '13:00'), plan('古宇利岛', '2027-01-11'), plan('万座毛', '2027-01-12')] };
const now = Date.parse('2027-01-10T08:30:00+09:00');
const store = new MemoryStore('C1');
store.begin('R1', '美ら海水族馆改到明天上午10点，古宇利岛不去了', undefined, now);
const calls: any[] = []; const texts: string[] = [];
const turn = runTurn({
  store, fetch, emit: (e: any) => { if (e.type === 'message_end' && e.entry.message.role === 'assistant') for (const b of e.entry.message.content) { if (b.type === 'toolCall') calls.push(b); if (b.type === 'text') texts.push(b.text); } },
  reader: {
    ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
    conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
    pendingReceiptIds: async () => [], receipt: async () => null, chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
  },
}, { runId: 'R1', conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey: requireKey(),
  env: { now, locale: 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false,
    model });
const result = await turn.result;
console.log(JSON.stringify(result));
for (const c of calls) console.log(c.name, JSON.stringify(c.arguments));
console.log(store.transcript.filter(e => e.message.role === 'toolResult').map(e => JSON.stringify(e.message.content)).join('\n'));
console.log(texts.join('\n---\n'));
const tripCalledLedger = texts.join('').split('这个账本').length - 1;
console.log(`「这个账本」in replies: ${tripCalledLedger} (expected 0)`);
if (process.argv[2]) save(process.argv[2], { model: model.id, date: new Date().toISOString(), result, calls, results: store.transcript.filter(e => e.message.role === 'toolResult').map(e => e.message.content), texts, tripCalledLedger });
