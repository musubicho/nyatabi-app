import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save, tokyo } from './support.ts';

const now = tokyo('2026-10-03T21:00:00');
const ledger = { id: 'L1', name: '冲绳', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null,
  startsOn: '2026-10-01', endsOn: '2026-10-05', timeZone: 'Asia/Tokyo' };
const participants = ['小明', '小周', '小林', '阿雨', '阿树'].map((name, index) => ({ id: `P${index + 1}`, name, isGuest: 0 }));
const facts = { ledger, participants, members: [{ participantId: 'P1', actorId: 'A1' }], exchangeRates: [], places: [], expenses: [], transfers: [], plans: [] };
const everyone = participants.map(person => person.name);
type Sample = { name: string; text: string; payer: string; treatBy?: string; treated?: string[]; itemTreats?: (string | null)[]; consumers?: string[] };
const samples: Sample[] = [
  { name: 'whole', text: '晚饭鳥貴族 9600 日元，五个人都在，这顿小周请。', payer: '小周', treatBy: '小周', treated: ['小明', '小林', '阿雨', '阿树'] },
  { name: 'treater-not-payer', text: '鳥貴族 9600 日元，五个人一起吃的，小周请客，不过是我先刷的卡。', payer: '小明', treatBy: '小周', treated: ['小明', '小林', '阿雨', '阿树'] },
  { name: 'partial-items', text: '居酒屋一共 12000 日元，我付的：饮料 2400 我请，烤串 9600 大家 AA。', payer: '小明', itemTreats: ['小明', null] },
  { name: 'cover-one', text: '午饭 8000 日元，我付的，大家 AA，但小林那份我出。', payer: '小明', treatBy: '小明', treated: ['小林'] },
  { name: 'treat-some', text: '晚饭 15000 日元我付的，五个人都在，我请小林和阿雨，其他人 AA。', payer: '小明', treatBy: '小明', treated: ['小林', '阿雨'] },
  { name: 'pay-not-treat', text: '晚饭 6000 日元我买单，大家 AA。', payer: '小明' },
  { name: 'personal', text: '我自己买了杯咖啡 180 日元。', payer: '小明', consumers: ['小明'] },
];

const same = (actual: string[], expected: string[]) => JSON.stringify([...new Set(actual)].sort()) === JSON.stringify([...expected].sort());
function treatedOf(treat: any, consumers: string[]): string[] {
  return treat.for ?? consumers.filter(name => name !== treat.by);
}
function score(sample: Sample, card: any): boolean {
  if (!card || card.payer !== sample.payer) return false;
  const consumers: string[] = card.consumers?.length ? card.consumers : everyone;
  const items: any[] = card.items ?? [];
  const lineTreats = items.length ? items.map(item => item.treat ?? card.treat ?? null) : [card.treat ?? null];
  if (sample.itemTreats) {
    return items.length === sample.itemTreats.length && sample.itemTreats.every((by, i) => (lineTreats[i]?.by ?? null) === by);
  }
  if (!sample.treatBy) {
    return lineTreats.every(treat => !treat) && !card.shares && (!sample.consumers || same(consumers, sample.consumers));
  }
  const treat = card.treat;
  return !items.length && treat?.by === sample.treatBy && same(treatedOf(treat, consumers), sample.treated!);
}

const rows: Record<string, any>[] = [];
const apiKey = requireKey();
for (const [index, sample] of samples.entries()) {
  const conversationId = `treat-eval-${index}`;
  const store = new MemoryStore(conversationId);
  store.begin('R1', sample.text, undefined, now);
  const calls: any[] = [];
  const texts: string[] = [];
  const turn = runTurn({ store, fetch,
    emit: (event: any) => {
      if (event.type !== 'message_end' || event.entry.message.role !== 'assistant') return;
      for (const block of event.entry.message.content) {
        if (block.type === 'toolCall') calls.push(block);
        if (block.type === 'text') texts.push(block.text);
      }
    },
    reader: { ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger,
      profile: async () => ({ displayName: '小明' }),
      conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
      pendingReceiptIds: async () => [], receipt: async () => null, chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [] },
  }, { runId: 'R1', conversationId, scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey,
    env: { now, locale: 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false, model });
  const result = await turn.result;
  const toolResults = store.transcript.filter(entry => entry.message.role === 'toolResult').map(entry => entry.message);
  const failedIds = new Set(toolResults.filter(message => message.isError).map(message => message.toolCallId));
  const cards = calls.filter(call => call.name === 'propose_expense' && !failedIds.has(call.id));
  const errors = toolResults.filter(message => message.isError).map(message => message.content);
  const correct = result.status === 'complete' && cards.length === 1 && score(sample, cards[0].arguments);
  rows.push({ ...sample, correct, status: result.status, calls, texts, errors });
  console.log(`${correct ? 'OK' : 'MISS'} ${sample.name}`);
  if (!correct) console.log(JSON.stringify({ result, calls, texts, errors }));
}
const summary = { correct: rows.filter(row => row.correct).length, total: rows.length, validationErrors: rows.reduce((count, row) => count + row.errors.length, 0) };
const date = new Date().toLocaleDateString('sv-SE');
const output = process.argv[2] ?? `evals/results/${date}-treat`;
save(`${output}/raw.json`, { date, model, summary, rows });
const command = `EVAL_API_KEY=… EVAL_MODEL=${model.id} EVAL_BASE_URL=${model.baseUrl} EVAL_API=${model.api} EVAL_PROVIDER=${model.provider} node evals/treat.ts ${output}`;
save(`${output}/summary.md`, `# Treat expense eval\n\nDate: ${date}\nModel: ${model.id}\n\nCommand:\n\n\`\`\`sh\n${command}\n\`\`\`\n\n${summary.correct}/${summary.total} passed; ${summary.validationErrors} validation errors.\n\n| Case | Result |\n|---|---|\n${rows.map(row => `| ${row.name} | ${row.correct ? 'PASS' : 'FAIL'} |`).join('\n')}\n`);
console.log(JSON.stringify(summary));
if (summary.correct !== summary.total) process.exitCode = 1;
