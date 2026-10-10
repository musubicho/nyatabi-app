import { readFileSync } from 'node:fs';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: '京都 2026', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-09-28', endsOn: '2026-10-03', timeZone: 'Asia/Tokyo' };
const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }],
  members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: [] };
const store = new MemoryStore('C1');
store.begin('R1', '记这张小票', undefined, Date.now());
store.transcript[0].message.content = [{ type: 'image', mimeType: 'image/jpeg', data: readFileSync(new URL('./fixtures/receipt.jpg', import.meta.url)).toString('base64') }, { type: 'text', text: '记这张小票' }];
const calls: any[] = [];
const texts: string[] = [];
const turn = runTurn({
  store, fetch, emit: (e: any) => { if (e.type === 'message_end' && e.entry.message.role === 'assistant') for (const b of e.entry.message.content) { if (b.type === 'toolCall') calls.push(b); if (b.type === 'text') texts.push(b.text); } },
  usage: r => console.error('usage', JSON.stringify(r.request), 'searches', r.searches),
  reader: {
    ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
    conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
    pendingReceiptIds: async () => ['4242'], receipt: async () => ({ expenseId: null }), chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
  },
}, { runId: 'R1', conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey: requireKey(),
  env: { now: Date.now(), locale: process.env.LOCALE ?? 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false,
  model });
const result = await turn.result;
console.log(JSON.stringify(result));
for (const c of calls) console.log(c.name, JSON.stringify(c.arguments, null, 1));
console.log(texts.join('\n---\n'));
if (process.argv[2]) save(process.argv[2], { model: model.id, date: new Date().toISOString(), result, calls, texts });
