import assert from 'node:assert/strict';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const tokyo = (iso: string) => Date.parse(`${iso}+09:00`);
const ledger = { id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'CNY', deletedAt: null, archivedAt: null, note: '和小周自驾', startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo' };
const participants = [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }];
const spend = (id: string, merchant: string, amount: number, payer: string, at: string) => ({
  expense: { id, merchant, currency: 'JPY', occurredAt: new Date(tokyo(at)).toISOString().replace('T', ' ').replace('Z', ''), timeZone: 'Asia/Tokyo', placeId: null, planId: null, deletedAt: null, endsAt: null, category: '餐饮' },
  lines: [{ id: `${id}L`, kind: 'item', splitRule: 'weighted', amountMinor: String(amount), sortOrder: '0' }],
  consumers: participants.map(p => ({ lineId: `${id}L`, participantId: p.id, weight: '1', exactMinor: null })),
  payments: [{ participantId: payer, amountMinor: String(amount) }] });
const plan = (f: any) => ({ id: f.title, ledgerId: 'L1', kind: 'sight', placeId: null, endPlaceId: null, startDate: null, startTime: null, endDate: null, endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null, createdAt: '2026-10-01 00:00:00.000', ...f });
const facts = { ledger, exchangeRates: [{ currency: 'JPY', rate: '0.048' }], participants, members: [{ participantId: 'U1', actorId: 'A1' }], places: [], transfers: [],
  plans: [plan({ kind: 'lodging', title: '恩纳住宿', startDate: '2027-01-10', endDate: '2027-01-12' }), plan({ title: '美ら海水族馆', startDate: '2027-01-10', startTime: '13:00' }), plan({ title: '古宇利岛' })],
  expenses: [spend('E1', '租车', 18000, 'U2', '2027-01-08T10:00:00'), spend('E2', '一兰拉面', 2980, 'U1', '2027-01-09T12:10:00')] };
const store = new MemoryStore('C1');
const past: [string, string, string][] = [
  ['2027-01-08T09:00:00', '我们到那霸了，先租车，租车 18000 日元小周付的', 'TOOL'],
  ['2027-01-08T20:00:00', '小周对花生过敏，以后推荐吃的都要避开花生', '记住了：小周花生过敏，之后推荐餐厅都会避开含花生的菜，比如花生豆腐（ジーマーミ豆腐）。'],
  ['2027-01-09T09:00:00', '今天想去首里城，停车方便吗？', '首里城有收费停车场，旺季上午 10 点前到比较好停。'],
  ['2027-01-09T12:20:00', '午饭一兰拉面 2980 我付的，两人平摊', '好的，这笔已经记好卡片：一兰拉面 2980 JPY，你付，两人平摊，确认后入账。'],
  ['2027-01-09T21:00:00', '明天去美ら海水族馆，门票是现场买还是要提前买？', '美ら海水族馆门票现场可买，便利店和官网也有预售，价格略便宜；下午 4 点后入馆有优惠票。'],
  ['2027-01-10T08:00:00', '水族馆下午 1 点去，从恩纳开车要多久？', '从恩纳开车到美ら海水族馆大约 1 小时 10 分钟，走 58 号国道转高速会快一点，建议 11:30 出发，路上吃午饭。'],
];
if (process.argv.includes('--location')) past.unshift(['2027-01-08T08:00:00', '现在附近有什么餐厅？', 'LOCATION']);
past.forEach(([at, user, reply], i) => {
  const seq = () => store.transcript.length + 1;
  store.runs.set(`P${i}`, { id: `P${i}`, userMessageId: `P${i}-user`, status: 'complete', createdAt: tokyo(at) });
  store.transcript.push({ id: `P${i}-user`, sequence: seq(), runId: `P${i}`, source: null, message: { role: 'user', content: user, timestamp: tokyo(at) } });
  if (reply === 'LOCATION') {
    store.transcript.push({ id: `P${i}:1`, sequence: seq(), runId: `P${i}`, source: null, message: { role: 'assistant', stopReason: 'toolUse', timestamp: tokyo(at),
      content: [{ type: 'toolCall', id: 'gps', name: 'get_current_location', arguments: {} }] } });
    store.transcript.push({ id: `P${i}:2`, sequence: seq(), runId: `P${i}`, source: `P${i}:1`, message: { role: 'toolResult', toolCallId: 'gps', toolName: 'get_current_location',
      content: [{ type: 'text', text: '<user_location status="available" scope="current_turn" latitude="26.123456" longitude="127.123456" accuracy_m="60" captured_at="2027-01-08T08:00:00+09:00"/>\n<nearby_places scope="current_turn"><place name="Transient QA 食堂" latitude="26.124456" longitude="127.123456" distance_m="111"/></nearby_places>' }], details: {}, isError: false, timestamp: tokyo(at) } });
    store.transcript.push({ id: `P${i}:3`, sequence: seq(), runId: `P${i}`, source: null, message: { role: 'assistant', stopReason: 'stop', timestamp: tokyo(at), content: [{ type: 'text', text: '附近候选里最近的是 Transient QA 食堂，直线约 111 米。' }] } });
  } else if (reply === 'TOOL') {
    store.transcript.push({ id: `P${i}:1`, sequence: seq(), runId: `P${i}`, source: null, message: { role: 'assistant', stopReason: 'toolUse', timestamp: tokyo(at),
      content: [{ type: 'text', text: '好的，生成记账卡片。' }, { type: 'toolCall', id: 'call_rent', name: 'propose_expense', arguments: { merchant: '租车', amount: '18000', currency: 'JPY', payer: '小周' } }] } });
    store.transcript.push({ id: `P${i}:2`, sequence: seq(), runId: `P${i}`, source: `P${i}:1`, message: { role: 'toolResult', toolCallId: 'call_rent', toolName: 'propose_expense',
      content: [{ type: 'text', text: '{"proposalId":"9001","status":"pending_confirmation"}' }], details: {}, isError: false, timestamp: tokyo(at) } });
    store.transcript.push({ id: `P${i}:3`, sequence: seq(), runId: `P${i}`, source: null, message: { role: 'assistant', stopReason: 'stop', timestamp: tokyo(at), content: [{ type: 'text', text: '已生成卡片：租车 18000 JPY，小周付，两人平摊。' }] } });
  } else {
    store.transcript.push({ id: `P${i}:1`, sequence: seq(), runId: `P${i}`, source: null, message: { role: 'assistant', stopReason: 'stop', timestamp: tokyo(at), content: [{ type: 'text', text: reply }] } });
  }
});
const captured: { label: string; body: any; response?: string }[] = [];
let label = '';
const reader: any = { ledgerFacts: async () => structuredClone(facts), activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
  conversation: async (id: string) => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
  pendingReceiptIds: async () => [], receipt: async () => null, chatHistory: async (_run: string, operation: string, args: any) => {
    const records = store.transcript.filter(e => e.runId?.startsWith('P') && e.message.role !== 'toolResult').map(e => ({
      message_id: e.id, role: e.message.role, source: 'text', text: typeof e.message.content === 'string' ? e.message.content : e.message.content.filter((b: any) => b.type === 'text').map((b: any) => b.text).join('\n'),
    }));
    if (operation === 'read') return { messages: records.filter(e => e.message_id === args.anchor_message_id), next_cursor: null, previous_cursor: null };
    return { matches: records.filter(e => args.queries.some((q: string) => q.split(/\s+/u).every(term => e.text.includes(term)))).slice(0, 20), has_more: false, next_cursor: null, coverage: { complete: true } };
  }, referenceMessages: async () => [], proposalCards: async () => [{ id: 'call_rent', kind: 'proposal', targetLedgerName: null, state: 'accepted', payload: '{"merchant":"租车","amount":"18000","currency":"JPY"}' }] };
const host: any = { store, reader, emit: () => {}, fetch: async (u: any, init: any) => {
  const body = JSON.parse(String(init.body)); const entry: any = { label, body, started: Date.now() }; captured.push(entry);
  const response = await fetch(u, init); const text = await response.clone().text();
  const events = text.split('\n').filter(l => l.startsWith('data: ')).map(l => { try { return JSON.parse(l.slice(6)); } catch { return {}; } });
  entry.ms = Date.now() - entry.started;
  entry.usage = events.find(e => e.type === 'message_start')?.message?.usage;
  entry.output = events.filter(e => e.type === 'message_delta').at(-1)?.usage?.output_tokens;
  entry.blocks = events.filter(e => e.type === 'content_block_start').map(e => e.content_block.type);
  entry.response = text.split('\n').filter(l => l.startsWith('data: ')).map(l => { try { const e = JSON.parse(l.slice(6)); return e.delta?.text ?? ''; } catch { return ''; } }).join('');
  return response; } };
async function turn(runId: string, text: string, at: string) {
  label = runId; store.begin(runId, text, undefined, tokyo(at));
  const r = await runTurn(host, { runId, conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, model, apiKey: requireKey(), env: { now: tokyo(at), locale: 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false }).result;
  store.runs.get(runId)!.status = 'complete'; return r;
}
console.log(await turn('BEFORE', '水族馆看完晚上吃什么？', '2027-01-10T15:00:00'));
const last = store.transcript.findLast(e => e.message.role === 'assistant')!;
last.message.usage = { ...(last.message.usage ?? {}), request: { input: 2000, cacheRead: 168_000, cacheWrite: 0 } };
console.log(await turn('AFTER', '晚饭定在恩纳那家海鲜居酒屋，有什么要提醒我们的？', '2027-01-10T17:30:00'));
console.log('sessions', JSON.stringify(store.sessions.map(s => ({ covered: s.coveredSequence, summary: s.summary }))));
save(process.argv[2], { model: model.id, date: new Date().toISOString(), sessions: store.sessions.map(s => ({ covered: s.coveredSequence, summary: s.summary })), calls: captured });
if (process.argv.includes('--location')) {
  assert.equal(store.sessions.length, 2, 'compaction did not run');
  assert.doesNotMatch(store.sessions[1].summary, /26\.123456|127\.123456|Transient QA|user_location|nearby_places/);
  assert.match(store.sessions[1].summary, /花生/);
}
console.log(captured.map(c => c.label + ' ' + (c.body.system ? 'sys' : '')).join(', '));
