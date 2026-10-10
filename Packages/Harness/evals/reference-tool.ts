import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: null, startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo' };
const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }], members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: [] };
const oldest = [
  { role: 'user', text: '明年 1 月 8 日到 12 日和小周去冲绳自驾。小周对花生过敏，吃饭一定要避开花生。' },
  { role: 'assistant', text: '记下了：小周花生过敏。' },
];
const filler = Array.from({ length: 12 }, (_, i) => ({ role: i % 2 ? 'assistant' : 'user', text: `关于第 ${i + 1} 个景点的讨论：` + '海边公路、水族馆、古宇利岛、国际通、首里城都可以考虑，时间安排上要看天气和开车距离。'.repeat(6) }));
const all = [...oldest, ...filler].map((m, i) => ({ id: String(1000 + i), ...m })).reverse();
const calls: string[] = [];
const store = new MemoryStore('C1');
const now = Date.parse('2027-01-10T18:00:00+09:00');
store.begin('R1', '晚饭想吃冲绳料理，建账的时候我们说过要注意什么吗？', undefined, now);
const turn = runTurn({ store, fetch, emit: (e: any) => { if (e.type === 'tool_start') calls.push(`TOOL ${e.name} ${JSON.stringify(e.arguments)}`); if (e.type === 'message_end' && e.entry.message.role === 'assistant') for (const b of e.entry.message.content) if (b.type === 'text') calls.push('TEXT ' + b.text); },
  reader: { ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
    conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: 'H1', referenceUntil: '2026-10-01 00:00:00.000' }),
    chatHistory: async (_run, operation, args) => {
      if (operation === 'read') return { messages: all.filter(m => m.id === args.anchor_message_id).map(m => ({ ...m, message_id: m.id, source: 'text' })) };
      const queries = args.queries as string[];
      return { matches: all.filter(m => queries.some(q => q.split(/\s+/u).every(term => m.text.toLowerCase().includes(term.toLowerCase())))).slice(0, 10).map(m => ({ ...m, message_id: m.id, source: 'text' })), has_more: false, next_cursor: null, coverage: { complete: true, scope: 'origin' } };
    }, referenceMessages: async (_c, _u, before, limit) => all.slice(before ? all.findIndex(m => m.id === before) + 1 : 0).slice(0, limit),
    pendingReceiptIds: async () => [], receipt: async () => null, proposalCards: async () => [] } },
  { runId: 'R1', conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey: requireKey(),
    env: { now, locale: 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false,
    model });
const result = await turn.result;
console.log(JSON.stringify(result));
console.log(calls.join('\n'));
if (process.argv[2]) save(process.argv[2], { model: model.id, date: new Date().toISOString(), result, calls });
