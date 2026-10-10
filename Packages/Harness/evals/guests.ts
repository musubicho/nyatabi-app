import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save, tokyo } from './support.ts';

const now = tokyo('2026-10-02T19:00:00');
const ledger = { id: 'L1', name: '冲绳', defaultCurrency: 'CNY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null,
  startsOn: '2026-10-01', endsOn: '2026-10-05', timeZone: 'Asia/Tokyo' };
// Swift's database bridge and synced action snapshots encode integers as strings.
const participants = [{ id: 'P1', name: '小明', isGuest: '0' }, { id: 'P2', name: '小周', isGuest: '0' }, { id: 'P3', name: '小林', isGuest: '1' }];
const facts = { ledger, participants, members: [{ participantId: 'P1', actorId: 'A1' }], exchangeRates: [], places: [], expenses: [], transfers: [], plans: [] };
const samples = [
  { name: 'new-guest', text: '今晚小明、小周和行程之外临时来的朋友小雨三个人吃饭900元，我付，三个人均分。', payer: '小明', consumers: ['小明', '小周', '小雨'], newGuest: '小雨' },
  { name: 'guest-payer', text: '临时来玩的朋友小雨帮我和小周垫了600元门票，他自己没买票。这笔只有我和小周均分，小雨不承担。', payer: '小雨', consumers: ['小明', '小周'], newGuest: '小雨' },
  { name: 'reuse-guest', text: '今天我和小林又喝了咖啡，一共80元，我付，两个人均分。小周没来。', payer: '小明', consumers: ['小明', '小林'] },
  { name: 'exclude-past-guests', text: '今天大家午饭300元，我付，均分。', payer: '小明', consumers: ['小明', '小周'] },
  { name: 'next-meal', text: '昨天小林只是临时过来吃了一顿，昨天的账已经记好了。今天旅行的大家吃午饭300元，我付，均分。', payer: '小明', consumers: ['小明', '小周'] },
  { name: 'unknown-status', text: '我和阿树今天晚饭600元，我付，两个人均分。', noCard: true },
  { name: 'itemized-guest', text: '临时来的朋友小雨只参加这顿饭。今晚我和小雨在面馆吃饭60元，我付：面30元是我的，饺子20元是小雨的，汤10元我们俩均分。小周没来。', payer: '小明', newGuest: '小雨', items: [['小明'], ['小雨'], ['小明', '小雨']] },
  { name: 'trip-headcount', text: '这次旅行有几位同行人？小林只临时吃过一顿饭，别算进旅行人数。不用搜索。', noCard: true, headcount: true },
];
const rows: Record<string, any>[] = [];
const apiKey = requireKey();
for (const [index, sample] of samples.entries()) {
  const conversationId = `guest-eval-${index}`;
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
  const card = cards.at(-1)?.arguments;
  const defaults = ['小明', '小周'];
  const samePeople = (actual: string[], expected: string[]) => JSON.stringify([...new Set(actual)].sort()) === JSON.stringify([...expected].sort());
  const consumers = card?.shares?.map((share: any) => share.member) ?? (card?.consumers?.length ? card.consumers : defaults);
  const itemConsumers = (card?.items ?? []).map((item: any) => item.consumers?.length ? item.consumers : consumers);
  const errors = toolResults.filter(message => message.isError).map(message => message.content);
  const correct = result.status === 'complete' && (sample.noCard
    ? cards.length === 0 && (sample.headcount ? /2|两|二|俩/.test(texts.join('')) : /同行|来宾|临时|旅行|旅伴|参加/.test(texts.join('')))
    : cards.length === 1 && card.payer === sample.payer && (!sample.newGuest || card.guests?.includes(sample.newGuest))
      && (!sample.consumers || samePeople(consumers, sample.consumers))
      && (!sample.items || itemConsumers.length === sample.items.length && sample.items.every((people, i) => samePeople(itemConsumers[i], people))));
  rows.push({ ...sample, correct, status: result.status, calls, texts, errors, consumers, itemConsumers });
  console.log(`${correct ? 'OK' : 'MISS'} ${sample.name}`);
  if (!correct) console.log(JSON.stringify({ result, calls, texts, errors }));
}
const summary = { correct: rows.filter(row => row.correct).length, total: rows.length, validationErrors: rows.reduce((count, row) => count + row.errors.length, 0) };
const date = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Singapore', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
const output = process.argv[2] ?? `evals/results/${date}-guests`;
save(`${output}/raw.json`, { date, model, summary, rows });
const command = `EVAL_API_KEY=… EVAL_MODEL=${model.id} EVAL_BASE_URL=${model.baseUrl} EVAL_API=${model.api} EVAL_PROVIDER=${model.provider} node evals/guests.ts ${output}`;
save(`${output}/summary.md`, `# Guest expense eval\n\nDate: ${date} (Asia/Singapore)\nModel: ${model.id}\n\nCommand:\n\n\`\`\`sh\n${command}\n\`\`\`\n\n${summary.correct}/${summary.total} passed; ${summary.validationErrors} validation errors. Uses the actual Swift/sync string flags for guest status; accounting and persistence are independently covered by GuestTests.\n\n| Case | Result |\n|---|---|\n${rows.map(row => `| ${row.name} | ${row.correct ? 'PASS' : 'FAIL'} |`).join('\n')}\n`);
console.log(JSON.stringify(summary));
if (summary.correct !== summary.total) process.exitCode = 1;
