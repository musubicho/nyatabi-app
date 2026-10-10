import { writeFileSync } from 'node:fs';
import type { ModelConfig } from '../src/configuration.ts';
import type { LedgerFacts, LedgerReader, ProposalCard, Row } from '../src/ports.ts';
import { assistLedgerForm, type HarnessHost, runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';

type Step = { type: 'text'; text: string } | { type: 'tool'; name: string; input: Record<string, unknown> };
let n = 1;
function sse(steps: Step[]): Response {
  const ev: unknown[] = [{ type: 'message_start', message: { id: 'm', type: 'message', role: 'assistant', model: 'x', content: [], stop_reason: null, usage: { input_tokens: 0, output_tokens: 0 } } }];
  steps.forEach((s, i) => {
    if (s.type === 'text') ev.push({ type: 'content_block_start', index: i, content_block: { type: 'text', text: '' } }, { type: 'content_block_delta', index: i, delta: { type: 'text_delta', text: s.text } });
    else ev.push({ type: 'content_block_start', index: i, content_block: { type: 'tool_use', id: `toolu_${n++}`, name: s.name, input: {} } }, { type: 'content_block_delta', index: i, delta: { type: 'input_json_delta', partial_json: JSON.stringify(s.input) } });
    ev.push({ type: 'content_block_stop', index: i });
  });
  ev.push({ type: 'message_delta', delta: { stop_reason: steps.some(s => s.type === 'tool') ? 'tool_use' : 'end_turn' }, usage: { output_tokens: 1 } }, { type: 'message_stop' });
  return new Response(ev.map(e => `event: ${(e as any).type}\ndata: ${JSON.stringify(e)}\n\n`).join(''), { headers: { 'content-type': 'text/event-stream' } });
}
const model: ModelConfig = { id: 'deepseek-flash', name: 'deepseek-flash', provider: 'deepseek', api: 'anthropic-messages', baseUrl: 'https://api.deepseek.com/anthropic',
  reasoning: false, input: ['text', 'image'], contextWindow: 1_000_000, maxTokens: 32768, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } };
const tokyo = (iso: string) => Date.parse(`${iso}+09:00`);
const ledger: Row = { id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: '和小周自驾，前两晚那霸后两晚恩纳', startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo' };
const plan = (f: Row): Row => ({ id: String(f.title), ledgerId: 'L1', kind: 'sight', placeId: null, endPlaceId: null, startDate: null, startTime: null, endDate: null, endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null, createdAt: '2026-10-01 00:00:00.000', ...f });
const participants: Row[] = [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }];
const spend = (id: string, merchant: string, amount: number, payer: string, at: string, category = '餐饮') => ({
  expense: { id, merchant, currency: 'JPY', occurredAt: new Date(tokyo(at)).toISOString().replace('T', ' ').replace('Z', ''), timeZone: 'Asia/Tokyo', placeId: null, planId: null, deletedAt: null, endsAt: null, category },
  lines: [{ id: `${id}L`, kind: 'item', splitRule: 'weighted', amountMinor: String(amount), sortOrder: '0' }],
  consumers: participants.map(p => ({ lineId: `${id}L`, participantId: p.id, weight: '1', exactMinor: null })),
  payments: [{ participantId: payer, amountMinor: String(amount) }] });
const facts: LedgerFacts = { ledger, exchangeRates: [{ currency: 'JPY', rate: '0.048' }], participants, members: [{ participantId: 'U1', actorId: 'A1' }], places: [], transfers: [],
  plans: [plan({ kind: 'lodging', title: '那霸住宿', startDate: '2027-01-08', endDate: '2027-01-10' }), plan({ kind: 'lodging', title: '恩纳住宿', startDate: '2027-01-10', endDate: '2027-01-12' }),
    plan({ title: '美ら海水族馆', startDate: '2027-01-10', startTime: '13:00', note: '最后入馆 17:30' }), plan({ title: '古宇利岛' })],
  expenses: [spend('E1', '租车', 18000, 'U2', '2027-01-08T10:00:00'), spend('E2', '国际通晚饭', 6400, 'U1', '2027-01-08T19:00:00')] };
let cards: ProposalCard[] = [];
const homeChat = [
  { role: 'user', text: '明年 1 月 8 日到 12 日和小周去冲绳自驾' },
  { role: 'assistant', text: '好呀！就你们两个人吗？住宿想怎么安排？' },
  { role: 'user', text: '就我俩。小周对花生过敏，吃的方面要注意，冲绳的ジーマーミ豆腐就是花生做的。' },
  { role: 'assistant', text: '记住了，推荐餐厅时会避开花生。住宿有想法吗？' },
  { role: 'user', text: '前两晚住那霸，方便逛国际通和首里城；后两晚住恩纳，离美ら海水族馆近一些。第三天中午想去水族馆，下午看海豚表演，傍晚去备濑福木林道散步。最后一天上午去古宇利岛，下午还车直接去机场。租车想订那霸机场附近的，押金尽量低一点，要有 ETC 卡。'.repeat(6) },
  { role: 'assistant', text: '安排得很顺：1/8 到达那霸取车、国际通晚饭；1/9 首里城和那霸市区；1/10 北上去恩纳，中午美ら海水族馆、傍晚备濑福木林道；1/11 恩纳海边和万座毛；1/12 上午古宇利岛，下午回那霸还车去机场。水族馆周末人多，建议提前买票。自驾注意冲绳限速普遍 40–60，高速 80。'.repeat(6) },
  { role: 'user', text: '好，就这样建吧' },
  { role: 'assistant', text: '好的，冲绳 2027 的卡片已生成，1/8–1/12，成员小周。' },
].map((m, i) => ({ id: `m${i + 1}`, ...m })).reverse();
let receipts: string[] = [];
const reader: LedgerReader = {
  ledgerFacts: async id => (id === 'L1' ? structuredClone(facts) : null), activeLedgers: async () => [ledger], ledger: async () => ledger,
  profile: async () => ({ displayName: '小明' }),
  conversation: async id => (id === 'H1' ? { id, scope: 'home', ledgerId: null, referenceConversationId: null, referenceUntil: null }
    : { id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: 'H1', referenceUntil: '2026-10-01 00:00:00.000' }),
  pendingReceiptIds: async () => receipts, receipt: async () => ({ expenseId: null }),
  chatHistory: async () => ({ messages: homeChat.map(m => ({ ...m, message_id: m.id, source: 'text' })) }), referenceMessages: async (_c, _u, before, limit) => {
    const start = before == null ? 0 : homeChat.findIndex(m => m.id === before) + 1;
    return homeChat.slice(start, start + limit);
  },
  proposalCards: async id => (id === 'C1' ? cards : []),
};
const captured: { label: string; body: any }[] = [];
let label = ''; let script: Step[][] = [];
const host = (store: MemoryStore): HarnessHost => ({ store, reader, emit: () => {}, fetch: async (_u, init) => {
  captured.push({ label: `${label} #${captured.filter(c => c.label.startsWith(label)).length + 1}`, body: JSON.parse(String(init?.body)) });
  return sse(script.shift()!);
} });
const store = new MemoryStore('C1');
async function turn(runId: string, text: string, at: string, steps: Step[][], env: Partial<{ locale: string; timeZone: string }> = {}, image = false, s = store, conv = 'C1', scope: any = { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }) {
  label = runId; script = steps;
  s.begin(runId, text, undefined, tokyo(at));
  if (image) s.transcript.at(-1)!.message.content = [{ type: 'image', mimeType: 'image/jpeg', data: 'BASE64…' }, { type: 'text', text }];
  const r = await runTurn(host(s), { runId, conversationId: conv, scope, model, apiKey: 'k', env: { now: tokyo(at), locale: 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1', ...env }, recover: false }).result;
  if (r.status !== 'complete') throw new Error(JSON.stringify(r));
  s.runs.get(runId)!.status = 'complete';
}
await turn('T1', '午饭一兰拉面 2980 日元我付的', '2027-01-10T12:10:00', [[{ type: 'text', text: '好的，生成记账卡片。' }, { type: 'tool', name: 'propose_expense', input: { merchant: '一兰拉面', amount: '2980', currency: 'JPY', payer: '小明', category: '餐饮' } }], [{ type: 'text', text: '已生成卡片：一兰拉面 2980 JPY，你付，两人均摊。' }]]);
facts.expenses.push(spend('E3', '一兰拉面', 2980, 'U1', '2027-01-10T12:10:00'));
cards = [{ id: 'toolu_1', kind: 'proposal', targetLedgerName: null, state: 'accepted', payload: JSON.stringify({ merchant: '一兰拉面', amount: '2980', currency: 'JPY' }) }];
await turn('T2', '今天下午什么安排', '2027-01-10T12:40:00', [[{ type: 'text', text: '下午 13:00 美ら海水族馆，最后入馆 17:30。' }]]);
participants.push({ id: 'U3', name: '阿杰', deletedAt: null }); ledger.note = null;
await turn('T3', '阿杰晚上到，晚饭算他一份', '2027-01-10T15:00:00', [[{ type: 'text', text: '好的，之后记晚饭时会把阿杰算进去。' }]]);
receipts = ['4242'];
await turn('T4', '记这张小票', '2027-01-10T19:30:00', [[{ type: 'text', text: '已按小票生成卡片。' }]], {}, true);
receipts = []; facts.expenses.push(spend('E4', '居酒屋', 8600, 'U1', '2027-01-10T19:00:00'));
cards = [...cards, { id: 'toolu_9', kind: 'proposal', targetLedgerName: null, state: 'accepted', payload: JSON.stringify({ merchant: '居酒屋', amount: '8600', currency: 'JPY' }) }];
await turn('T4b', '谢谢', '2027-01-10T19:35:00', [[{ type: 'text', text: '不客气。' }]]);
await turn('T5', 'What did we spend today?', '2027-01-10T21:00:00', [[{ type: 'text', text: 'Today: 2980 JPY at Ichiran and 8600 JPY at the izakaya.' }]], { locale: 'en-US' });
await turn('T6', '明天午饭有什么要注意的？', '2027-01-10T21:10:00', [[{ type: 'text', text: '我先看一下建账时的对话。' }, { type: 'tool', name: 'read_chat_history', input: { scope: 'origin', anchor_message_id: 'm3' } }], [{ type: 'text', text: '小周对花生过敏，明天午饭避开ジーマーミ豆腐这类花生做的菜。' }]], { locale: 'en-US' });
const last = store.transcript.findLast(e => e.message.role === 'assistant')!;
(last.message as any).usage = { input: 1, cacheRead: 0, cacheWrite: 0, output: 1, request: { input: 1000, cacheRead: 170_000, cacheWrite: 0 } };
await turn('T7', 'OK, what time should we leave tomorrow?', '2027-01-10T21:30:00', [[{ type: 'text', text: '<summary>2027-01-10 Sun 12:10 用户报午饭一兰拉面 2980 JPY 由小明付，建了卡片 toolu_1。15:00 阿杰晚上加入，晚饭算他一份。19:30 用户拍了居酒屋小票，按小票建了卡片 toolu_9（8600 JPY）。</summary>' }], [{ type: 'text', text: 'Leave around 9:00 to reach Kouri Island before the crowds.' }]], { locale: 'en-US' });
const home = new MemoryStore('H1');
await turn('H1', '下个月想去京都', '2027-01-10T21:30:00', [[{ type: 'text', text: '几号到几号，和谁去？' }]], {}, false, home, 'H1', { kind: 'home', ledgerId: null, defaultTargetId: null });
label = 'F1'; script = [[{ type: 'text', text: '填好了。' }]];
const formEnv = { now: tokyo('2026-10-01T10:00:00'), locale: 'zh-CN', timeZone: 'Asia/Shanghai', actorId: 'A1' };
const f1 = await assistLedgerForm(host(new MemoryStore('F')), { conversationId: 'F', knowsMe: true, form: { name: '', note: '', members: [], currency: 'JPY', settlementCurrency: 'CNY' }, text: '1 月 8 日到 12 日和小周去冲绳', history: [], model, apiKey: 'k', env: formEnv }).result;
label = 'F2'; script = [[{ type: 'text', text: '改好了。' }]];
await assistLedgerForm(host(new MemoryStore('F')), { conversationId: 'F', knowsMe: true, form: { name: '冲绳 2027', note: '', members: ['小周'], currency: 'JPY', settlementCurrency: 'CNY' }, text: '再加上阿杰', history: f1.history, model, apiKey: 'k', env: { ...formEnv, now: tokyo('2026-10-01T10:05:00') } }).result;
writeFileSync(process.argv[2], JSON.stringify(captured, null, 1));
console.log(captured.map(c => c.label).join(', '));
