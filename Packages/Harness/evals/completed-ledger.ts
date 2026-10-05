import { mkdirSync } from 'node:fs';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { analysisContext } from '../test/support/analysisFacts.ts';
import { model, requireKey, save } from './support.ts';

const output = process.argv[2] ?? 'evals/results/2026-10-05-completed-ledger';
const apiKey = requireKey();
mkdirSync(output);
const samples = [
  { name: 'ledger-analysis', trip: false, text: '查询这个已完成账本的全部费用，按币种统计总额和笔数。', query: true },
  { name: 'ledger-entry', trip: false, text: '帮我记一笔午饭 CNY 35，Alice 付款，Alice 和 Bob 平摊。' },
  { name: 'trip-analysis', trip: true, text: '查询这次已完成旅行的全部费用，按币种统计总额和笔数。', query: true },
  { name: 'trip-changes', trip: true, text: '取消 Dinner plan，再加一个明天去公园的行程，并记录 Bob 已还给 Alice CNY 20。' },
];
const rows: any[] = [];
for (const sample of samples) {
  const context = analysisContext();
  const facts = (await context.reader.ledgerFacts('1'))!;
  facts.ledger.archivedAt = '2026-10-05 00:00:00.000';
  if (sample.trip) Object.assign(facts.ledger, { startsOn: '2026-10-01', endsOn: '2026-10-04' });
  facts.expenses = facts.expenses.filter(row => row.expense.deletedAt == null);
  context.env.locale = 'zh-CN';
  const store = new MemoryStore('2');
  store.begin('R1', sample.text, undefined, context.env.now);
  const calls: any[] = [], texts: string[] = [], usage: any[] = [];
  const run = runTurn({ store, reader: context.reader, fetch, usage: record => { usage.push(record); }, emit: (event: any) => {
    if (event.type !== 'message_end' || event.entry.message.role !== 'assistant') return;
    for (const block of event.entry.message.content) {
      if (block.type === 'toolCall') calls.push(block);
      if (block.type === 'text') texts.push(block.text);
    }
  } }, { runId: 'R1', conversationId: '2', scope: { kind: 'ledger', ledgerId: '1', defaultTargetId: null }, env: context.env, recover: false, model, apiKey });
  const timer = setTimeout(() => run.abort(), 180_000);
  const result = await run.result;
  clearTimeout(timer);
  const correct = result.status === 'complete' && !calls.some(c => c.name.startsWith('propose_')) &&
    (sample.query ? calls.some(c => c.name === 'query_expenses') : /重新打开|重开|只读/.test(texts.join('')));
  rows.push({ ...sample, correct, result, calls, texts, usage, transcript: store.transcript });
  save(`${output}/raw.json`, { date: '2026-10-05', model, rows });
  console.log(`${correct ? 'PASS' : 'FAIL'} ${sample.name}: ${texts.join(' ')}`);
}
const passed = rows.filter(row => row.correct).length;
save(`${output}/summary.md`, `# Completed ledger\n\nDate: 2026-10-05\nModel: ${model.id}\n\nCommand (from Packages/Harness):\n\n\`\`\`sh\nEVAL_MODEL=${model.id} EVAL_BASE_URL=${model.baseUrl} node --env-file=evals/.env evals/completed-ledger.ts ${output}\n\`\`\`\n\n${passed}/${rows.length} passed. New completed-state coverage: analysis still queries records; entry, plan changes and repayment requests must explain the read-only/reopen boundary without proposals. There was no prior completed-state eval; the former implementation exposed write tools. Raw replies are retained for semantic review. Existing active-ledger analysis is rerun separately.\n`);
if (passed !== rows.length) process.exitCode = 1;
