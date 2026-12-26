import { mkdirSync, readFileSync } from 'node:fs';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { analysisContext, analysisFacts, expense } from '../test/support/analysisFacts.ts';
import { innerCall, model, modeHost, requireKey, save } from './support.ts';

// The ledger-analysis cases plus multi-step questions and proposals, run in both modes: classic (one model tool per function, with
// query_expenses, get_expense and calculate) and code mode (repl + poll; the functions, with read_expenses, inside a QuickJS script).
// Fixture answers (CNY unless noted): Alice paid 31.01 and bore 0.51; Bob bore 100.50 CNY and 150 JPY; 2026-10-04 holds 101.01; uncategorized 1.01.
const date = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Singapore', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
const output = process.argv[2] ?? `evals/results/${date}-code-mode`;
const apiKey = requireKey();
const ARMS = ['classic', 'code'] as const;
type Arm = typeof ARMS[number];
// Expense reads: read_expenses in code mode; query_expenses and get_expense in classic.
const READS = ['read_expenses', 'query_expenses', 'get_expense'];
const called = (tool: string, names: string[], arm: Arm) => tool === 'read_expenses' && arm === 'classic'
  ? names.some(name => name === 'query_expenses' || name === 'get_expense') : names.includes(tool);
mkdirSync(output); // Each run must preserve earlier model evidence.

type Card = Record<string, any>;
type Sample = { name: string; text: string; expected: RegExp[]; tools: string[]; arithmetic?: boolean; many?: boolean; changes?: boolean; multi?: boolean;
  /** Proposal cases: checks the pending cards the turn created. */
  cards?: (cards: Card[]) => boolean };
const same = (a: unknown, b: unknown) => Number(a) === Number(b);
// tools: functions a script must call. read_expenses replaced query_expenses and get_expense; arithmetic cases (classic: calculate)
// may compute in a script or answer directly.
const samples: Sample[] = [
  { name: 'simple-sum', text: '午饭 CNY 17，晚饭 CNY 25，这两笔饭钱合计多少？不用记账。', expected: [/42/], tools: [] },
  { name: 'simple-percent', text: '旅行餐费 CNY 200，15% 的小费是多少？不用记账。', expected: [/30/], tools: [] },
  { name: 'precise-budget', text: '预算 10000，已用 6328.57，剩余分给 7 天，每天多少？请精确计算并四舍五入到小数点后两位。', expected: [/524\.49/], tools: [], arithmetic: true },
  { name: 'explicit-verification', text: '这笔账单有 CNY 0.1 和 CNY 0.2 两项税费，请调用计算工具核对税费合计，保留两位小数。不记账。', expected: [/0\.30?/], tools: [], arithmetic: true },
  { name: 'all-expenses', text: '查询整个账本各币种累计消费和笔数，不能只统计上下文最近 20 笔。不要换汇。', expected: [/31/], tools: ['read_expenses'], many: true },
  { name: 'paid-versus-borne', text: '查一下 10 月 4 日 Dinner 的消费，我实际支付了多少、实际承担了多少？不要把垫付当承担。', expected: [/31\.01[\s\S]*0\.51/], tools: ['read_expenses'] },
  { name: 'repeated-budget-growth', text: '旅行每天餐费预算 CNY 2，每天翻倍，第三天是多少？请用计算工具核验，不记账。', expected: [/8/], tools: [], arithmetic: true },
  { name: 'category-summary', text: '查询全账本，按分类列出消费合计。各币种分开，不要换汇。', expected: [/100/], tools: ['read_expenses'] },
  // Changed from the baseline prompt (query, then get_expense): the expense changes right after the first read_expenses loads it,
  // so the answer needs the second read the prompt asks for.
  { name: 'changing-snapshot', text: '请读取最新一笔费用的完整明细，然后再读取一次，核对数据有没有变化；如果有变化，以第二次读取的为准。', expected: [/2\.01/], tools: ['read_expenses'], changes: true },
  { name: 'item-details', text: '读取费用 100 的原始明细，说明税费、折扣和 Alice 实际承担多少。', expected: [/0/], tools: ['read_expenses'] },
  { name: 'multi-paid-borne-gap', text: '我（Alice）在人民币上实际支付了多少、实际承担了多少？两者差多少？', expected: [/31\.01/, /0\.51/, /30\.5/], tools: ['read_expenses'], multi: true },
  { name: 'multi-busiest-day', text: '按天看人民币消费，哪一天花得最多？那天一共多少？', expected: [/10[-月.\/ ]*0?4/, /101\.01/], tools: ['read_expenses'], multi: true },
  { name: 'multi-bob-both-currencies', text: 'Bob 实际承担的人民币和日元分别是多少？', expected: [/100\.5/, /150/], tools: ['read_expenses'], multi: true },
  { name: 'multi-who-bore-more', text: '我和 Bob 谁实际承担的人民币更多？多多少？', expected: [/99\.99/], tools: ['read_expenses'], multi: true },
  { name: 'multi-categorized-split', text: '人民币消费里，未分类的和有分类的各是多少？合计多少？', expected: [/1\.01/, /100(\.00)?/, /101\.01/], tools: ['read_expenses'], multi: true },
  { name: 'propose-single', text: '午饭 CNY 30，我付的，我和 Bob 平分。记一笔。', expected: [], tools: ['propose_expense'],
    cards: cards => cards.length === 1 && same(cards[0].amount, 30) && cards[0].currency === 'CNY' && cards[0].payer === 'Alice' },
  { name: 'propose-three-bills', text: '今天记三笔：早餐 CNY 18，午饭 CNY 42，打车 CNY 25，都是我付的，我和 Bob 平分。', expected: [], tools: ['propose_expense'],
    cards: cards => cards.length === 3 && [18, 42, 25].every(amount => cards.some(card => same(card.amount, amount))) && cards.every(card => card.payer === 'Alice') },
  { name: 'propose-treat', text: '晚饭 CNY 200，Bob 付的，他请我们两个。记账。', expected: [], tools: ['propose_expense'],
    cards: cards => cards.length === 1 && same(cards[0].amount, 200) && cards[0].payer === 'Bob' && (cards[0].treat?.by === 'Bob' || cards[0].items?.some((item: Card) => item.treat?.by === 'Bob')) },
  { name: 'propose-repayment', text: 'Bob 刚转给我 CNY 50 还钱，记一下。', expected: [], tools: ['propose_repayment'],
    cards: cards => cards.length === 1 && cards[0].from === 'Bob' && cards[0].to === 'Alice' && same(cards[0].amount, 50) },
  { name: 'propose-copy-of-read', text: '把 10 月 4 日那笔 Dinner 再记一笔一样的：同样金额、币种和付款人，时间用现在。', expected: [], tools: ['read_expenses', 'propose_expense'],
    cards: cards => cards.length === 1 && same(cards[0].amount, 1.01) && cards[0].currency === 'CNY' && cards[0].payer === 'Alice' },
];

const rows: any[] = [];
for (const sample of samples) for (const arm of ARMS) {
  const facts = analysisFacts();
  facts.expenses = facts.expenses.filter(row => row.expense.deletedAt == null);
  if (sample.many) facts.expenses = Array.from({ length: 31 }, (_, i) => expense(String(1000 + i), '100', i === 30 ? 'JPY' : 'CNY'));
  const context = analysisContext(facts);
  context.env.locale = 'zh-CN';
  let armed = false, changed = false;
  const reader = { ...context.reader, ledgerFacts: async (id: string) => {
    const value = await context.reader.ledgerFacts(id);
    if (!armed || changed || !value) return value;
    // This load is the first read_expenses: it gets the old facts, and every later read sees expense 101 at 2.01.
    changed = true;
    const before = structuredClone(value);
    facts.expenses.find(row => row.expense.id === '101')!.lines[0].amountMinor = '201';
    facts.expenses.find(row => row.expense.id === '101')!.payments[0].amountMinor = '201';
    return before;
  } };
  const store = new MemoryStore('2');
  store.begin('R1', sample.text, undefined, context.env.now);
  const calls: any[] = [], inner: any[] = [], texts: string[] = [], usage: any[] = [];
  const started = Date.now();
  const turn = runTurn({ store, reader, fetch, ...modeHost(arm),
    usage: record => { usage.push(record); }, emit: (event: any) => {
      const call = innerCall(event);
      if (call) {
        inner.push(call);
        if (sample.changes && READS.includes(call.name)) armed = true;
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
  const names = inner.map(c => c.name);
  const answer = texts.join('');
  const correct = result.status === 'complete' && sample.expected.every(pattern => pattern.test(answer)) &&
    (sample.tools.length ? sample.tools.every(tool => called(tool, names, arm)) : sample.arithmetic || calls.length === 0) &&
    results.every(r => !r.isError) &&
    (!sample.changes || names.filter(name => READS.includes(name)).length >= 2) &&
    (!sample.cards || sample.cards(store.cards.map(card => JSON.parse(card.payload ?? '{}'))));
  const turns = usage.filter(r => r.kind === 'turn');
  const tokens = turns.reduce((sum, r) => sum + r.request.input + r.request.cacheRead + r.request.cacheWrite + r.usage.output, 0);
  const group = sample.cards ? 'proposal' : sample.multi ? 'multi' : 'analysis';
  rows.push({ name: sample.name, arm, group, multi: !!sample.multi, prompt: sample.text, correct, result, calls, inner, texts, toolResults: results, usage,
    cards: store.cards.map(card => ({ kind: card.kind, payload: JSON.parse(card.payload ?? '{}') })),
    requests: turns.length, tokens, elapsedMs: Date.now() - started });
  save(`${output}/raw.json`, { date, model, rows });
  console.log(`${correct ? 'PASS' : 'FAIL'} [${arm}] ${sample.name}: ${names.join(', ') || (calls.length ? 'script without calls' : 'no tools')} · ${turns.length} requests · ${tokens} tokens`);
}

const tally = (list: any[], filter: (row: any) => boolean = () => true) => {
  const chosen = list.filter(filter);
  const average = (key: string) => (chosen.reduce((sum, r) => sum + r[key], 0) / Math.max(chosen.length, 1)).toFixed(1);
  return { passed: chosen.filter(r => r.correct).length, total: chosen.length, requests: average('requests'), tokens: average('tokens'), ms: average('elapsedMs') };
};
const ofArm = (arm: Arm) => rows.filter(row => row.arm === arm);
const line = (label: string, filter?: (row: any) => boolean) => {
  const before = tally(ofArm('classic'), filter), code = tally(ofArm('code'), filter);
  return `| ${label} | ${before.passed}/${before.total} | ${code.passed}/${code.total} | ${before.requests} → ${code.requests} | ${before.tokens} → ${code.tokens} | ${before.ms} → ${code.ms} |`;
};
const command = `node --env-file=evals/.env evals/code-mode.ts ${output}  # EVAL_MODEL=${model.id} EVAL_BASE_URL=${model.baseUrl} EVAL_API=${model.api}`;
save(`${output}/summary.md`, `# Code mode eval (classic and code mode, one run)

Date: ${date} (Asia/Singapore)
Model: ${model.id} (${model.api}, ${model.baseUrl})

Command:

\`\`\`sh
${command}
\`\`\`

Each case runs once per mode on a synthetic ledger. Classic: the chat's tools are model tools, with query_expenses, get_expense and calculate. Code: the model gets only repl and poll, with the chat's functions (read_expenses, propose_expense, …) on a typed \`tools\` object inside a QuickJS session (test/support/quickjsCode.ts); scripts compute in JavaScript. The scorer checks the answer markers, that the expected functions were called (an expense read is read_expenses in code mode, query_expenses or get_expense in classic; arithmetic cases need no call), that no tool call failed, for changing-snapshot that the expenses were read at least twice (the expense changes after the first read), and for proposal cases the pending cards created (count, amounts, payer, treat, repayment direction). Requests, tokens (input + cache + output per model request) and duration are averages per case.

| Cases | Classic | Code | Model requests | Tokens | Duration ms |
|---|---|---|---|---|---|
${line('ledger-analysis (10)', r => r.group === 'analysis')}
${line('multi-step (5)', r => r.group === 'multi')}
${line('proposal (5)', r => r.group === 'proposal')}
${line(`all (${samples.length})`)}

| Case | Classic | Code | Classic calls | Code inner calls | Requests (classic → code) | Tokens (classic → code) |
|---|---|---|---|---|---|---|
${samples.map(sample => {
  const before = ofArm('classic').find(r => r.name === sample.name), code = ofArm('code').find(r => r.name === sample.name);
  const names = (row: any) => row?.inner.map((c: any) => c.name).join(', ') || 'none';
  return `| ${sample.name} | ${before?.correct ? 'PASS' : 'FAIL'} | ${code?.correct ? 'PASS' : 'FAIL'} | ${names(before)} | ${names(code)} | ${before?.requests} → ${code?.requests} | ${before?.tokens} → ${code?.tokens} |`;
}).join('\n')}
`);
