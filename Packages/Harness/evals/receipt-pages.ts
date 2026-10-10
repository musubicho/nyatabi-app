import { readFileSync } from 'node:fs';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: '日常', defaultCurrency: 'CNY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: null,
  startsOn: null, endsOn: null, timeZone: 'Asia/Shanghai' };
const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }],
  members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: [] };
const order = (process.env.PAGES ?? '1,2,3').split(',');
const pages = order.map(n => readFileSync(new URL(`./fixtures/receipt-pages-${n}.jpg`, import.meta.url)).toString('base64'));
const expected: [string, string][] = [['腐乳', '8.53'], ['柠檬汁', '13.02'], ['金枪鱼', '8.71'], ['意大利面', '8.71'], ['榨菜', '3.96'],
  ['鸡蛋', '0'], ['柠檬茶', '6.95'], ['巧乐兹', '14.78'], ['德芙', '19.18'], ['西瓜', '8.71']];
const runs = Number(process.env.RUNS ?? 3);
const text = process.env.PROMPT ?? '记这张小票';

async function run(index: number) {
  const store = new MemoryStore('C1');
  store.begin(`R${index}`, text, undefined, Date.now());
  store.transcript[0].message.content = [...pages.map(data => ({ type: 'image', mimeType: 'image/jpeg', data })), { type: 'text', text }];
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
  }, { runId: `R${index}`, conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey: requireKey(),
    env: { now: Date.parse('2026-10-07T00:15:00+08:00'), locale: 'zh-CN', timeZone: 'Asia/Shanghai', actorId: 'A1' }, recover: false, model });
  const result = await turn.result;
  return { result, calls, texts, score: score(calls.filter(c => c.name === 'propose_expense').at(-1)?.arguments), proposals: calls.filter(c => c.name === 'propose_expense').length };
}

function score(args: any) {
  if (!args) return { pass: false, reason: 'no propose_expense' };
  const items: any[] = args.items ?? [];
  const lines = expected.map(([key, amount]) => {
    const hits = items.filter(i => String(i.name).includes(key));
    return { key, count: hits.length, amountOk: hits.length === 1 && Number(hits[0].amount) === Number(amount) };
  });
  const unmatched = items.filter(i => !expected.some(([key]) => String(i.name).includes(key))).map(i => `${i.name} ${i.amount}`);
  const sum = items.reduce((s, i) => s + Number(i.amount), 0);
  const missing = lines.filter(l => l.count === 0 && l.key !== '鸡蛋').map(l => l.key);
  const duplicated = lines.filter(l => l.count > 1).map(l => l.key);
  const wrongAmount = lines.filter(l => l.count === 1 && !l.amountOk).map(l => l.key);
  const total = Number(args.amount);
  const pass = total === 92.55 && Math.abs(sum - total) < 0.005 && !missing.length && !duplicated.length && !wrongAmount.length;
  return { pass, total, itemSum: Number(sum.toFixed(2)), itemCount: items.length, missing, duplicated, wrongAmount, unmatched,
    merchant: args.merchant, occurredAt: args.occurred_at, receiptId: args.receipt_id };
}

const out = [];
for (let i = 1; i <= runs; i++) {
  const r = await run(i);
  console.log(`run ${i}`, `proposals ${r.proposals}`, JSON.stringify(r.score));
  out.push(r);
}
console.log(`pass ${out.filter(r => r.score.pass).length}/${runs}`);
if (process.argv[2]) save(process.argv[2], { model: model.id, date: new Date().toISOString(), prompt: text, pages: order, runs: out });
