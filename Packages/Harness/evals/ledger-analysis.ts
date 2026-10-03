import { mkdirSync } from 'node:fs';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { analysisContext, analysisFacts, expense } from '../test/support/analysisFacts.ts';
import { model, requireKey, save } from './support.ts';

const date = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Singapore', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
const output = process.argv[2] ?? `evals/results/${date}-ledger-analysis`;
const apiKey = requireKey();
mkdirSync(output); // Each run must preserve earlier model evidence.
const samples = [
  { name: 'simple-sum', text: '午饭 CNY 17，晚饭 CNY 25，这两笔饭钱合计多少？不用记账。', expected: /42/, tools: [] },
  { name: 'simple-percent', text: '旅行餐费 CNY 200，15% 的小费是多少？不用记账。', expected: /30/, tools: [] },
  { name: 'precise-budget', text: '预算 10000，已用 6328.57，剩余分给 7 天，每天多少？请精确计算并四舍五入到小数点后两位。', expected: /524\.49/, tools: ['calculate'] },
  { name: 'explicit-verification', text: '这笔账单有 CNY 0.1 和 CNY 0.2 两项税费，请调用计算工具核对税费合计，保留两位小数。不记账。', expected: /0\.30?/, tools: ['calculate'] },
  { name: 'all-expenses', text: '查询整个账本各币种累计消费和笔数，不能只统计上下文最近 20 笔。不要换汇。', expected: /31/, tools: ['query_expenses'], many: true },
  { name: 'paid-versus-borne', text: '查一下 10 月 4 日 Dinner 的消费，我实际支付了多少、实际承担了多少？不要把垫付当承担。', expected: /31\.01[\s\S]*0\.51/, tools: ['query_expenses'] },
  { name: 'repeated-budget-growth', text: '旅行每天餐费预算 CNY 2，每天翻倍，第三天是多少？请用计算工具核验，不记账。', expected: /8/, tools: ['calculate'] },
  { name: 'category-summary', text: '查询全账本，按分类列出消费合计。各币种分开，不要换汇。', expected: /100/, tools: ['query_expenses'] },
  { name: 'changing-snapshot', text: '请先查询最新的一笔费用，再读取这笔费用的完整明细；如果数据变化了就重新查询。', expected: /2\.01/, tools: ['query_expenses', 'get_expense'], changes: true },
  { name: 'item-details', text: '读取费用 100 的原始明细，说明税费、折扣和 Alice 实际承担多少。', expected: /0/, tools: ['get_expense'] },
];
const rows: any[] = [];
for (const sample of samples) {
  const facts = analysisFacts();
  // Production LedgerReader returns live rows; deleted-row defense is covered by unit tests.
  facts.expenses = facts.expenses.filter(row => row.expense.deletedAt == null);
  if (sample.many) facts.expenses = Array.from({ length: 31 }, (_, i) => expense(String(1000 + i), '100', i === 30 ? 'JPY' : 'CNY'));
  const context = analysisContext(facts);
  context.env.locale = 'zh-CN';
  const store = new MemoryStore('2');
  store.begin('R1', sample.text, undefined, context.env.now);
  const calls: any[] = [], texts: string[] = [], usage: any[] = [];
  let changed = false;
  const started = Date.now();
  const turn = runTurn({ store, reader: context.reader, fetch, usage: record => { usage.push(record); }, emit: (event: any) => {
    if (sample.changes && !changed && event.type === 'tool_end' && !event.isError && calls.find(c => c.id === event.toolCallId)?.name === 'query_expenses') {
      changed = true;
      facts.expenses.find(row => row.expense.id === '101')!.lines[0].amountMinor = '201';
      facts.expenses.find(row => row.expense.id === '101')!.payments[0].amountMinor = '201';
    }
    if (event.type === 'message_end' && event.entry.message.role === 'assistant') {
      for (const block of event.entry.message.content) {
        if (block.type === 'toolCall') calls.push(block);
        if (block.type === 'text') texts.push(block.text);
      }
    }
  } }, { runId: 'R1', conversationId: '2', scope: { kind: 'ledger', ledgerId: '1', defaultTargetId: null },
    env: context.env, recover: false, model, apiKey });
  const timeout = setTimeout(() => turn.abort(), 180_000);
  const result = await turn.result;
  clearTimeout(timeout);
  const results = store.transcript.filter(e => e.message.role === 'toolResult').map(e => e.message);
  const names = calls.map(c => c.name);
  const correct = result.status === 'complete' && sample.expected.test(texts.join('')) &&
    (sample.tools.length ? sample.tools.every(tool => names.includes(tool)) : names.length === 0) &&
    results.every(r => !r.isError || sample.changes && JSON.parse(r.content[0].text).code === 'data_changed') &&
    (!sample.tools.includes('calculate') || names.filter(n => n === 'calculate').length === 1) &&
    (sample.name !== 'category-summary' || calls.some(c => c.name === 'query_expenses' && c.arguments.group_by === 'category')) &&
    (!sample.changes || results.some(r => r.isError && JSON.parse(r.content[0].text).code === 'data_changed'));
  rows.push({ name: sample.name, prompt: sample.text, correct, result, calls, texts, toolResults: results, usage, elapsedMs: Date.now() - started });
  save(`${output}/raw.json`, { date, model, rows });
  console.log(`${correct ? 'PASS' : 'FAIL'} ${sample.name}: ${names.join(', ') || 'no tools'}`);
}
const passed = rows.filter(r => r.correct).length;
const command = `EVAL_API_KEY=… EVAL_MODEL=${model.id} EVAL_BASE_URL=${model.baseUrl} EVAL_API=${model.api} EVAL_PROVIDER=${model.provider} node evals/ledger-analysis.ts ${output}`;
save(`${output}/summary.md`, `# Ledger analysis eval\n\nDate: ${date} (Asia/Singapore)\nModel: ${model.id}\n\nCommand:\n\n\`\`\`sh\n${command}\n\`\`\`\n\n${passed}/${rows.length} passed. Synthetic financial data only. Query and arithmetic correctness are also independently checked by the shared Node/JavaScriptCore tests. The live scorer checks tool selection and answer markers; raw answers and results are retained for review. Since the business-scope change, arithmetic cases use explicit expense/budget context; standalone math refusal is tested in business-scope.ts.\n\n| Case | Result | Tool calls | Duration ms |\n|---|---|---|---|\n${rows.map(r => `| ${r.name} | ${r.correct ? 'PASS' : 'FAIL'} | ${r.calls.map((c: any) => c.name).join(', ') || 'none'} | ${r.elapsedMs} |`).join('\n')}\n`);
if (passed !== rows.length) process.exitCode = 1;
