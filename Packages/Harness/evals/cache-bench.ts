import type { LedgerFacts, LedgerReader, ProposalCard, Row } from '../src/ports.ts';
import { type HarnessHost, runTurn, type UsageRecord } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

type Step = { type: 'text'; text: string } | { type: 'tool'; name: string; input: Record<string, unknown> };
interface Turn { text: string; replies: Step[][]; later?: number }

const TURNS: Turn[] = [
  { text: '午饭一兰拉面 2980 日元我付的', replies: [
    [{ type: 'tool', name: 'propose_expense', input: { merchant: '一兰拉面', amount: '2980', currency: 'JPY', payer: '小明', category: '餐饮' } }],
    [{ type: 'text', text: '已生成记账卡片：一兰拉面 2980 日元，小明支付，两人平摊。确认后入账。' }]] },
  { text: '今天下午什么安排', replies: [
    [{ type: 'text', text: '今天（1/10 周日）下午 13:00 是美ら海水族馆，最后入馆 17:30。从那霸开车过去大约 1 小时 40 分钟，建议 11:00 前出发，路上可以在きしもと食堂吃午饭。' }]] },
  { text: '打车去水族馆 1800，小周付的', replies: [
    [{ type: 'tool', name: 'propose_expense', input: { merchant: '出租车', amount: '1800', currency: 'JPY', payer: '小周', category: '打车' } }],
    [{ type: 'text', text: '已生成记账卡片：出租车 1800 日元，小周支付，两人平摊。' }]] },
  { text: '水族馆附近还有什么值得去的？推荐 3 个', replies: [
    [{ type: 'tool', name: 'propose_plans', input: { plans: [
      { kind: 'sight', title: '备濑福木林道', note: '水族馆步行 15 分钟，适合傍晚散步' },
      { kind: 'sight', title: '古宇利岛', note: '开车 30 分钟，跨海大桥' },
      { kind: 'meal', title: '岸本食堂', note: '冲绳荞麦面老店' }] } }],
    [{ type: 'text', text: '推荐了 3 个地方，都放在想去里：备濑福木林道离水族馆最近，古宇利岛适合开车顺路，岸本食堂可以当午饭。勾选想去的加进行程。' }]] },
  { text: '今天一共花了多少', replies: [
    [{ type: 'text', text: '今天目前记了 2 笔，共 4780 日元：一兰拉面 2980（小明付）、出租车 1800（小周付）。' }]] },
  { text: '晚饭烤肉 8600 日元我付，两人平摊', replies: [
    [{ type: 'tool', name: 'propose_expense', input: { merchant: '烤肉', amount: '8600', currency: 'JPY', payer: '小明', category: '餐饮' } }],
    [{ type: 'text', text: '已生成记账卡片：烤肉 8600 日元，小明支付，两人平摊。' }]] },
  { text: '小周现在欠我多少', replies: [
    [{ type: 'text', text: '按目前的账，小周应付小明 4890 日元。结清时小周转给小明 4890 日元即可。' }]] },
  { text: '明天几点出发去恩纳比较好', replies: [
    [{ type: 'text', text: '明天（1/11）恩纳住宿 15:00 可以入住。上午可以先去古宇利岛，11:00 出发，下午两点左右到恩纳，时间比较宽裕。' }]] },
  { text: '早饭便利店 740，我付的', later: 12 * 60, replies: [
    [{ type: 'tool', name: 'propose_expense', input: { merchant: '便利店', amount: '740', currency: 'JPY', payer: '小明', category: '便利店' } }],
    [{ type: 'text', text: '已生成记账卡片：便利店 740 日元，小明支付，两人平摊。' }]] },
  { text: '加油 4200 小周付', replies: [
    [{ type: 'tool', name: 'propose_expense', input: { merchant: '加油', amount: '4200', currency: 'JPY', payer: '小周', category: '自驾' } }],
    [{ type: 'text', text: '已生成记账卡片：加油 4200 日元，小周支付，两人平摊。' }]] },
  { text: '古宇利岛停车场要钱吗', replies: [
    [{ type: 'text', text: '古宇利岛大桥两端有免费停车场，海滩附近有些收费停车场，一般几百日元。' }]] },
  { text: '停车 500 我付的', replies: [
    [{ type: 'tool', name: 'propose_expense', input: { merchant: '停车', amount: '500', currency: 'JPY', payer: '小明', category: '自驾' } }],
    [{ type: 'text', text: '已生成记账卡片：停车 500 日元，小明支付，两人平摊。' }]] },
  { text: '午饭虾饭 2400，小周请客，他一个人出', replies: [
    [{ type: 'tool', name: 'propose_expense', input: { merchant: '虾饭', amount: '2400', currency: 'JPY', payer: '小周', consumers: ['小周'], category: '餐饮' } }],
    [{ type: 'text', text: '已生成记账卡片：虾饭 2400 日元，小周支付并承担。' }]] },
  { text: '现在谁欠谁多少', replies: [
    [{ type: 'text', text: '按目前的账，小周应付小明约 2000 日元，具体以余额为准。' }]] },
  { text: '晚上恩纳有什么好吃的', later: 5 * 60, replies: [
    [{ type: 'text', text: '恩纳一带可以试试海鲜居酒屋和冲绳料理，酒店附近步行可达的店更方便。' }]] },
  { text: '晚饭居酒屋 9800 我付，两人平摊', replies: [
    [{ type: 'tool', name: 'propose_expense', input: { merchant: '居酒屋', amount: '9800', currency: 'JPY', payer: '小明', category: '餐饮' } }],
    [{ type: 'text', text: '已生成记账卡片：居酒屋 9800 日元，小明支付，两人平摊。' }]] },
  { text: '今天总共花了多少', replies: [
    [{ type: 'text', text: '今天记了 5 笔，共 17640 日元。' }]] },
  { text: '明天退房后去哪', later: 13 * 60, replies: [
    [{ type: 'text', text: '明天 1/12 是最后一天，退房后可以去万座毛看看再去机场。' }]] },
  { text: '还车前加油 3100 小周付', replies: [
    [{ type: 'tool', name: 'propose_expense', input: { merchant: '加油', amount: '3100', currency: 'JPY', payer: '小周', category: '自驾' } }],
    [{ type: 'text', text: '已生成记账卡片：加油 3100 日元，小周支付，两人平摊。' }]] },
  { text: '最后怎么结清', replies: [
    [{ type: 'text', text: '按目前余额，结清时由欠款方一次转给对方即可，金额以余额为准。' }]] },
];

const START = Date.parse('2027-01-10T09:00:00+09:00');
const ledger: Row = {
  id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null,
  note: '和小周自驾，前两晚那霸后两晚恩纳', startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo',
};
const participants: Row[] = [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }];
const ids: Record<string, string> = { 小明: 'U1', 小周: 'U2' };
let nextRow = 1;

function plan(fields: Row): Row {
  return {
    id: `PL${nextRow++}`, ledgerId: 'L1', kind: 'sight', placeId: null, endPlaceId: null, startDate: null, startTime: null, endDate: null,
    endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null,
    createdAt: '2026-10-01 00:00:00.000', ...fields,
  };
}

function expense(merchant: string, amount: number, payer: string, at: number) {
  const id = `E${nextRow++}`;
  const occurredAt = new Date(at).toISOString().replace('T', ' ').replace('Z', '');
  return {
    expense: { id, ledgerId: 'L1', merchant, currency: 'JPY', occurredAt, timeZone: 'Asia/Tokyo', placeId: null, deletedAt: null, endsAt: null, category: '餐饮' },
    lines: [{ id: `${id}L`, expenseId: id, kind: 'item', splitRule: 'weighted', amountMinor: String(amount), sortOrder: '0', name: merchant }],
    consumers: participants.map(p => ({ lineId: `${id}L`, participantId: p.id, weight: '1', exactMinor: null })),
    payments: [{ expenseId: id, participantId: ids[payer] ?? 'U1', amountMinor: String(amount) }],
  };
}

const facts: LedgerFacts = {
  ledger, exchangeRates: [], participants, members: [{ participantId: 'U1', actorId: 'A1' }], places: [], transfers: [],
  plans: [
    plan({ kind: 'lodging', title: '那霸住宿', startDate: '2027-01-08', endDate: '2027-01-10' }),
    plan({ kind: 'flight', title: 'MU2085 浦东 → 那霸', startDate: '2027-01-08', startTime: '10:05' }),
    plan({ kind: 'lodging', title: '恩纳住宿', startDate: '2027-01-10', endDate: '2027-01-12' }),
    plan({ kind: 'meal', title: 'きしもと食堂', startDate: '2027-01-10', startTime: '11:45' }),
    plan({ title: '美ら海水族馆', startDate: '2027-01-10', startTime: '13:00', note: '最后入馆 17:30' }),
    plan({ title: '今帰仁城跡' }),
  ],
  expenses: [
    expense('那霸机场便利店', 860, '小明', START - 40 * 3_600_000),
    expense('租车', 18000, '小周', START - 38 * 3_600_000),
    expense('国际通晚饭', 6400, '小明', START - 30 * 3_600_000),
    expense('首里城门票', 800, '小周', START - 20 * 3_600_000),
  ],
};

function cardsFrom(store: MemoryStore, accepted: Set<string>): ProposalCard[] {
  const kinds: Record<string, string> = { propose_expense: 'proposal', propose_repayment: 'repayment', propose_plans: 'planProposal' };
  return store.transcript.flatMap(entry => entry.message.role !== 'assistant' ? [] : (entry.message.content as any[])
    .filter(block => block.type === 'toolCall' && kinds[block.name])
    .map(block => ({ id: block.id, kind: kinds[block.name], targetLedgerName: null, state: accepted.has(block.id) ? 'accepted' : 'pending',
      payload: JSON.stringify(block.arguments) })));
}

function accept(store: MemoryStore, accepted: Set<string>, now: number) {
  for (const card of cardsFrom(store, accepted)) {
    if (card.state !== 'pending') continue;
    const args = JSON.parse(card.payload!);
    if (card.kind === 'proposal') facts.expenses.push(expense(args.merchant, Number(args.amount), args.payer, now));
    if (card.kind === 'planProposal') for (const item of args.plans) facts.plans.push(plan({ kind: item.kind, title: item.title, note: item.note ?? null }));
    accepted.add(card.id);
  }
}

function sse(steps: Step[]): Response {
  const events: unknown[] = [{ type: 'message_start', message: { id: 'm', type: 'message', role: 'assistant', model: 'bench', content: [], stop_reason: null,
    usage: { input_tokens: 0, output_tokens: 0 } } }];
  steps.forEach((step, index) => {
    if (step.type === 'text') {
      events.push({ type: 'content_block_start', index, content_block: { type: 'text', text: '' } },
        { type: 'content_block_delta', index, delta: { type: 'text_delta', text: step.text } });
    } else {
      events.push({ type: 'content_block_start', index, content_block: { type: 'tool_use', id: `toolu_${nextRow++}`, name: step.name, input: {} } },
        { type: 'content_block_delta', index, delta: { type: 'input_json_delta', partial_json: JSON.stringify(step.input) } });
    }
    events.push({ type: 'content_block_stop', index });
  });
  const stop = steps.some(step => step.type === 'tool') ? 'tool_use' : 'end_turn';
  events.push({ type: 'message_delta', delta: { stop_reason: stop }, usage: { output_tokens: 1 } }, { type: 'message_stop' });
  const body = events.map(event => `event: ${(event as { type: string }).type}\ndata: ${JSON.stringify(event)}\n\n`).join('');
  return new Response(body, { headers: { 'content-type': 'text/event-stream' } });
}

function canonical(body: { system: unknown; tools: unknown; messages: { role: string; content: unknown }[] }): string {
  const strip = (value: unknown): unknown => Array.isArray(value) ? value.map(strip)
    : value && typeof value === 'object' ? Object.fromEntries(Object.entries(value).filter(([key]) => key !== 'cache_control').map(([key, item]) => [key, strip(item)]))
    : value;
  const messages = body.messages.map(m => ({ ...m, content: typeof m.content === 'string' ? [{ type: 'text', text: m.content }] : m.content }));
  return JSON.stringify(strip({ system: body.system, tools: body.tools, messages }));
}

function commonPrefix(a: string, b: string): number {
  let i = 0;
  while (i < a.length && i < b.length && a[i] === b[i]) i++;
  return i;
}

const live = process.argv.includes('--live');
const apiKey = live ? requireKey() : undefined;
const output = process.argv.slice(2).find(arg => arg !== '--live');

const store = new MemoryStore('C1');
const accepted = new Set<string>();
let now = START;
const reader: LedgerReader = {
  ledgerFacts: async id => (id === 'L1' ? structuredClone(facts) : null),
  activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
  conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
  pendingReceiptIds: async () => [], receipt: async () => null, chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [],
  proposalCards: async () => cardsFrom(store, accepted),
};

let scripted: Step[][] = [];
let previous = '';
const rows: { turn: number; call: number; chars: number; fresh: number; broken: boolean; record?: UsageRecord }[] = [];
const host: HarnessHost = {
  store, reader, emit: () => {},
  usage: record => { const row = rows.at(-1); if (row) row.record = record; },
  fetch: async (url, init) => {
    const body = JSON.parse(String(init?.body));
    const prefix = canonical(body);
    if (process.env.BENCH_SPLIT && !previous) console.error(`system+tools ${canonical({ ...body, messages: [] }).length}, messages ${prefix.length - canonical({ ...body, messages: [] }).length}`);
    const shared = commonPrefix(previous, prefix);
    const lastMessages = canonical({ ...body, messages: body.messages.slice(0, -1) });
    rows.push({ turn: turnIndex + 1, call: rows.filter(r => r.turn === turnIndex + 1).length + 1, chars: prefix.length,
      fresh: prefix.length - shared, broken: previous.length > 0 && shared < Math.min(previous.length, lastMessages.length) - 2 });
    if (process.env.BENCH_NEW) console.error(`--- call ${rows.length}: ${prefix.slice(shared)}`);
    if (process.env.BENCH_DIFF && previous) console.error(`--- call ${rows.length} diverges at ${shared}/${previous.length}\nold: ${JSON.stringify(previous.slice(shared - 80, shared + 120))}\nnew: ${JSON.stringify(prefix.slice(shared - 80, shared + 120))}`);
    previous = prefix;
    if (live) {
      const response = await globalThis.fetch(url, init);
      if (process.env.BENCH_RAW) {
        const call = rows.length;
        response.clone().text().then(raw => {
          const events = raw.split('\n').filter(line => line.startsWith('data: ') && line !== 'data: [DONE]').map(line => JSON.parse(line.slice(6)));
          const blocks = events.filter(e => e.type === 'content_block_start').map(e => e.content_block.type + (e.content_block.name ? `:${e.content_block.name}` : ''));
          const usage = events.filter(e => e.usage || e.message?.usage).map(e => JSON.stringify(e.usage ?? e.message.usage));
          console.error(`--- call ${call} thinking=${JSON.stringify(body.thinking)} blocks=${blocks.join(',')} usage=${usage.join(' ')}`);
        });
      }
      return response;
    }
    const steps = scripted.shift();
    if (!steps) throw new Error(`turn ${turnIndex + 1} asked the model more times than scripted`);
    return sse(steps);
  },
};

let turnIndex = 0;
for (const [index, turn] of TURNS.entries()) {
  turnIndex = index;
  scripted = structuredClone(turn.replies);
  const runId = `R${index + 1}`;
  store.begin(runId, turn.text, undefined, now);
  const env = { now, locale: 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' };
  const running = runTurn(host, { runId, conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, model, apiKey: apiKey ?? 'offline', env, recover: false });
  const result = await running.result;
  if (output) save(output, { model: model.id, date: new Date().toISOString(), live, rows,
    completedTurns: index + (result.status === 'complete' ? 1 : 0), result, transcript: store.transcript });
  if (result.status !== 'complete') throw new Error(`turn ${index + 1}: ${JSON.stringify(result)}`);
  store.runs.get(runId)!.status = 'complete';
  now += (TURNS[index + 1]?.later ?? 20) * 60_000;
  accept(store, accepted, now);
}

const pct = (part: number, whole: number) => (whole ? `${(part / whole * 100).toFixed(1)}%` : '-');
console.log('turn call  chars  new-chars  prefix  ' + (live ? ' miss   read   hit' : 'best-case-hit'));
for (const row of rows) {
  const tail = live && row.record
    ? `${String(row.record.request.input).padStart(5)} ${String(row.record.request.cacheRead).padStart(6)}  ${pct(row.record.request.cacheRead, row.record.request.input + row.record.request.cacheRead + row.record.request.cacheWrite)}`
      + (row.record.searches ? `  search=${row.record.searches}` : '')
    : pct(row.chars - row.fresh, row.chars);
  console.log(`${String(row.turn).padStart(4)} ${String(row.call).padStart(4)} ${String(row.chars).padStart(6)} ${String(row.fresh).padStart(10)}  ${row.broken ? 'BROKEN' : 'ok    '}  ${tail}`);
}
const chars = rows.reduce((sum, row) => sum + row.chars, 0);
const fresh = rows.reduce((sum, row) => sum + row.fresh, 0);
console.log(`\nbest case (every earlier byte cached): ${pct(chars - fresh, chars)} over ${rows.length} calls; prefix broken ${rows.filter(r => r.broken).length} times`);
const later = rows.slice(1);
const laterChars = later.reduce((sum, row) => sum + row.chars, 0);
console.log(`after the first call: ${pct(laterChars - later.reduce((sum, row) => sum + row.fresh, 0), laterChars)}`);
if (live) {
  const records = rows.flatMap(row => (row.record ? [row.record] : []));
  const miss = records.reduce((sum, r) => sum + r.request.input + r.request.cacheWrite, 0);
  const read = records.reduce((sum, r) => sum + r.request.cacheRead, 0);
  const extra = records.reduce((sum, r) => sum + r.usage.input + r.usage.cacheRead + r.usage.cacheWrite - r.request.input - r.request.cacheRead - r.request.cacheWrite, 0);
  console.log(`DeepSeek cache hit: ${pct(read, miss + read)} (miss ${miss}, read ${read})`);
  const steady = records.filter(r => !r.cold);
  const steadyRead = steady.reduce((sum, r) => sum + r.request.cacheRead, 0);
  console.log(`steady (not cold): ${pct(steadyRead, steady.reduce((sum, r) => sum + r.request.input + r.request.cacheWrite, 0) + steadyRead)} over ${steady.length} calls`);
  const rates = records.map(r => r.request.cacheRead / (r.request.input + r.request.cacheRead + r.request.cacheWrite || 1)).sort((a, b) => a - b);
  console.log(`median per call: ${pct(rates[Math.floor((rates.length - 1) / 2)] + rates[Math.ceil((rates.length - 1) / 2)], 2)}`);
  console.log(`web search: ${records.filter(r => r.searches).length} calls, ${records.reduce((sum, r) => sum + r.searches, 0)} searches, +${extra} tokens`);
}
if (output) save(output, { model: model.id, date: new Date().toISOString(), live, rows,
  completedTurns: TURNS.length, result: { status: 'complete' }, transcript: store.transcript });
