import { assistLedgerForm } from '../src/turn.ts';
import type { LedgerReader } from '../src/ports.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: '大阪', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-10-15', endsOn: '2026-10-19', timeZone: 'Asia/Tokyo' };
const facts = { ledger, exchangeRates: [], members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: [],
  participants: [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小王', deletedAt: null }, { id: 'U3', name: '小李', deletedAt: null }] };

type Sample = {
  name: string; text: string; locale?: string;
  amount?: number; currency?: string; payer?: string; consumers?: string[] | 'any'; treat?: string; mention?: string;
};
const samples: Sample[] = [
  { name: 'zh all named, even split', text: '和小王小李吃拉面3000日元我付的平分', amount: 3000, currency: 'JPY', payer: '小明', consumers: 'any' },
  { name: 'zh homophone 评分', text: '和小王吃拉面3000日元我付的评分', amount: 3000, currency: 'JPY', payer: '小明', consumers: ['小明', '小王'] },
  { name: 'zh other payer, nobody named', text: '小王付了出租车2400', amount: 2400, currency: 'JPY', payer: '小王' },
  { name: 'zh treat', text: '我请客和小李喝咖啡1200日元', amount: 1200, currency: 'JPY', payer: '小明', consumers: ['小明', '小李'], treat: '小明' },
  { name: 'zh non-member left out', text: '和小张吃寿司5000日元我付的', amount: 5000, currency: 'JPY', payer: '小明', mention: '小张' },
  { name: 'zh alone, no split', text: '便利店买水三百日元', amount: 300, currency: 'JPY', payer: '小明' },
  { name: 'en named in pinyin', text: 'Dinner with Wang, 4500 yen, I paid, split evenly', locale: 'en-US', amount: 4500, currency: 'JPY', payer: '小明', consumers: ['小明', '小王'] },
  { name: 'ja other payer', text: '小李と居酒屋で8000円、小李が払った', locale: 'ja-JP', amount: 8000, currency: 'JPY', payer: '小李', consumers: ['小明', '小李'] },
  { name: 'zh other currency', text: '在上海机场吃饭85块', amount: 85, currency: 'CNY', payer: '小明' },
  { name: 'zh amount missing', text: '和小王吃了拉面' },
];
const only = process.env.ONLY?.split(',');
const runs = Number(process.env.RUNS ?? 1);
const sameSet = (a: string[] = [], b: string[] = []) => a.length === b.length && a.every(name => b.includes(name));

async function run(sample: Sample) {
  const drafts: any[] = [], texts: string[] = [];
  const reader: LedgerReader = {
    ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
    conversation: async () => { throw new Error('a form run reads no conversation'); },
    chatHistory: async () => { throw new Error('a form run reads no history'); }, referenceMessages: async () => [], proposalCards: async () => [],
  };
  const host = {
    store: new MemoryStore('C1'), fetch, reader, usage: () => {},
    emit: (e: any) => {
      if (e.type === 'expense_draft') drafts.push(e.draft);
      if (e.type === 'message_end' && e.entry.message.role === 'assistant') {
        for (const block of e.entry.message.content) if (block.type === 'text') texts.push(block.text);
      }
    },
  };
  const env = { now: Date.parse('2026-10-17T20:00:00+09:00'), locale: sample.locale ?? 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' };
  const started = Date.now();
  await assistLedgerForm(host, { kind: 'expense', conversationId: 'S1', knowsMe: true, history: [], model, apiKey: requireKey(), env, ledgerId: 'L1',
    form: null, text: sample.text, images: [] }).result;
  const ms = Date.now() - started;
  const card = drafts.at(-1);
  const reply = texts.join('\n');
  const checks: Record<string, boolean> = sample.amount === undefined
    ? { noDraft: drafts.length === 0 }
    : {
      drafted: drafts.length === 1,
      amount: Number(card?.amount) === sample.amount,
      currency: card?.currency === sample.currency,
      payer: card?.payer === sample.payer,
      consumers: sample.consumers === 'any' || (sample.consumers ? sameSet(card?.consumers, sample.consumers) : card?.consumers === undefined || sameSet(card?.consumers, [sample.payer!])),
      noGuests: !card?.guests?.length,
      treat: sample.treat ? card?.treat?.by === sample.treat : card?.treat === undefined,
      mention: sample.mention ? reply.includes(sample.mention) && !(card?.consumers ?? []).includes(sample.mention) : true,
    };
  return { name: sample.name, text: sample.text, checks, pass: Object.values(checks).every(Boolean), card, reply, ms };
}

const results = [];
for (let i = 0; i < runs; i++) for (const sample of samples.filter(s => !only || only.includes(s.name))) {
  const result = await run(sample);
  results.push(result);
  console.log(result.pass ? 'PASS' : 'FAIL', result.name, `${result.ms}ms`, JSON.stringify(result.checks));
  console.log(' ', JSON.stringify(result.card), '|', result.reply);
}
const passed = results.filter(r => r.pass).length;
const median = [...results.map(r => r.ms)].sort((a, b) => a - b)[Math.floor(results.length / 2)];
console.log(`model ${model.id}: ${passed}/${results.length} spoken expenses fully correct, median ${median} ms`);
if (process.argv[2]) save(process.argv[2], { model: model.id, date: new Date().toISOString(), runs, passed, total: results.length, medianMs: median, results });
