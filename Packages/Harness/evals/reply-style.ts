import type { LedgerFacts, Row } from '../src/ports.ts';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const out = process.argv[2];

const NOW = Date.parse('2027-01-10T14:00:00+09:00');
const ledger: Row = {
  id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null,
  note: '和小周自驾，前两晚那霸后两晚恩纳', startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo',
};
const participants: Row[] = [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }];
let nextRow = 1;
const plan = (fields: Row): Row => ({
  id: `PL${nextRow++}`, ledgerId: 'L1', kind: 'sight', placeId: null, endPlaceId: null, startDate: null, startTime: null, endDate: null,
  endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null,
  createdAt: '2026-10-01 00:00:00.000', ...fields,
});
function expense(merchant: string, category: string, amount: number, payer: string, hoursAgo: number) {
  const id = `E${nextRow++}`;
  const occurredAt = new Date(NOW - hoursAgo * 3_600_000).toISOString().replace('T', ' ').replace('Z', '');
  return {
    expense: { id, ledgerId: 'L1', merchant, currency: 'JPY', occurredAt, timeZone: 'Asia/Tokyo', placeId: null, deletedAt: null, endsAt: null, category },
    lines: [{ id: `${id}L`, expenseId: id, kind: 'item', splitRule: 'weighted', amountMinor: String(amount), sortOrder: '0', name: merchant }],
    consumers: participants.map(p => ({ lineId: `${id}L`, participantId: p.id, weight: '1', exactMinor: null })),
    payments: [{ expenseId: id, participantId: payer, amountMinor: String(amount) }],
  };
}
const facts: LedgerFacts = {
  ledger, exchangeRates: [], participants, members: [{ participantId: 'U1', actorId: 'A1' }], places: [], transfers: [],
  plans: [
    plan({ kind: 'lodging', title: '那霸住宿', startDate: '2027-01-08', endDate: '2027-01-10' }),
    plan({ kind: 'lodging', title: '恩纳住宿', startDate: '2027-01-10', endDate: '2027-01-12' }),
    plan({ kind: 'meal', title: 'きしもと食堂', startDate: '2027-01-10', startTime: '11:45' }),
    plan({ title: '美ら海水族馆', startDate: '2027-01-10', startTime: '15:00', note: '最后入馆 17:30，18:30 闭馆' }),
    plan({ title: '今帰仁城跡' }),
  ],
  expenses: [
    expense('那霸机场便利店', '餐饮', 860, 'U1', 50),
    expense('租车', '交通', 18000, 'U2', 48),
    expense('那霸住宿', '住宿', 24000, 'U1', 46),
    expense('国际通晚饭', '餐饮', 6400, 'U1', 40),
    expense('首里城门票', '门票', 800, 'U2', 26),
    expense('加油', '交通', 3100, 'U2', 3),
  ],
};

type Scope = 'home' | 'trip';
const samples: { id: string; scope: Scope; text: string }[] = [
  { id: 'chat-hello', scope: 'home', text: '在吗' },
  { id: 'chat-advice', scope: 'home', text: '最近有点累，想周末出去玩一下，有什么建议吗' },
  { id: 'home-record', scope: 'home', text: '我想记一笔午饭 1200 日元' },
  { id: 'total', scope: 'trip', text: '到目前为止一共花了多少' },
  { id: 'breakdown', scope: 'trip', text: '按类别帮我列一下明细' },
  { id: 'balance', scope: 'trip', text: '小周现在欠我多少钱' },
  { id: 'record', scope: 'trip', text: '刚才午饭 きしもと食堂 2400 日元，我付的，两人平分' },
  { id: 'plan-when', scope: 'trip', text: '后天去今帰仁城跡，大概安排在什么时候比较好' },
  { id: 'fact', scope: 'trip', text: '水族馆几点关门' },
  { id: 'plan-day', scope: 'trip', text: '帮我规划一下明天一整天' },
  { id: 'cannot', scope: 'trip', text: '你能帮我删掉租车那笔吗' },
  { id: 'thanks', scope: 'trip', text: '谢谢！今天玩得很开心' },
];

const LIST = /^\s*([-*•]|\d+[.、)])\s/;
const MAX_CHARS = 60;

function isList(bubble: string): boolean {
  const lines = bubble.split('\n').filter(line => line.trim());
  return lines.some(line => LIST.test(line)) || lines.length >= 3;
}

function score(messages: { text: string; parts: string[] }[]) {
  const issues: string[] = [];
  const notes: string[] = [];
  let bubbles = 0;
  for (const { text, parts } of messages) {
    bubbles += parts.length;
    if (parts.length > 5) issues.push(`${parts.length} bubbles in one message`);
    if (/\S[ \t]*<next\/>|<next\/>[ \t]*\S/.test(text)) notes.push('inline <next/>');
    if (/\n[ \t]*\n/.test(text)) notes.push('blank-line split');
    if (/^#{1,6}\s/m.test(text)) issues.push('heading');
    if (/^\s*\|.*\|\s*$/m.test(text)) issues.push('table');
    if (/^\s*(-{3,}|\*{3,})\s*$/m.test(text)) issues.push('rule');
    for (let i = 0; i + 1 < parts.length; i++) {
      const tail = parts[i].split('\n').at(-1)!;
      if (LIST.test(tail) && LIST.test(parts[i + 1].split('\n')[0])) issues.push('list split by <next/>');
    }
    for (const p of parts) if (!isList(p) && [...p].length > MAX_CHARS) issues.push(`long bubble (${[...p].length})`);
  }
  const names = new Set(participants.map(p => p.name as string));
  for (const nick of messages.map(m => m.text).join('').match(/[小老阿]?[\u4e00-\u9fff][哥姐弟妹]/g) ?? []) if (![...names].some(n => nick.includes(n))) notes.push(`nickname? ${nick}`);
  return { bubbles, issues, notes, pass: issues.length === 0 };
}

async function run(sample: typeof samples[number], index: number) {
  const store = new MemoryStore(`C${index}`);
  store.begin(`R${index}`, sample.text, undefined, NOW);
  const messages = new Map<string, { text: string; parts: string[] }>();
  const tools: string[] = [];
  const turn = runTurn({
    store, fetch,
    emit: (e: any) => {
      if (e.type === 'tool_start') tools.push(e.name);
      if (e.type === 'segment') {
        const message = messages.get(e.messageId) ?? { text: '', parts: [] };
        message.parts.push(e.text);
        messages.set(e.messageId, message);
      }
      if (e.type === 'message_end' && messages.has(e.entry.id)) {
        messages.get(e.entry.id)!.text = e.entry.message.content.filter((b: any) => b.type === 'text').map((b: any) => b.text).join('\n\n');
      }
    },
    reader: {
      ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
      conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
      pendingReceiptIds: async () => [], receipt: async () => null, chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
    },
  }, {
    runId: `R${index}`, conversationId: `C${index}`, apiKey: requireKey(), recover: false, model,
    scope: sample.scope === 'home' ? { kind: 'home', ledgerId: null, defaultTargetId: null } : { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null },
    env: { now: NOW, locale: 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' },
  });
  const result = await turn.result;
  const replies = [...messages.values()];
  return { ...sample, result, tools, messages: replies, ...score(replies) };
}

const rows = [];
for (let i = 0; i < samples.length; i += 4) rows.push(...await Promise.all(samples.slice(i, i + 4).map((s, j) => run(s, i + j))));

for (const row of rows) {
  console.log(`\n### ${row.id} — ${row.pass ? 'PASS' : 'FAIL'} — ${row.bubbles} bubbles${row.tools.length ? ` — tools: ${row.tools.join(', ')}` : ''}${row.issues.length ? ` — ${row.issues.join('; ')}` : ''}${row.notes.length ? ` — notes: ${[...new Set(row.notes)].join('; ')}` : ''}`);
  console.log(`> ${row.text}`);
  for (const message of row.messages) for (const part of message.parts) console.log(`  [${part.replace(/\n/g, '\n   ')}]`);
  if (row.result.status !== 'complete') console.log(`  result: ${JSON.stringify(row.result)}`);
}
const passed = rows.filter(r => r.pass).length;
const avg = (rows.reduce((n, r) => n + r.bubbles, 0) / rows.length).toFixed(1);
console.log(`\nmodel=${model.id}: ${passed}/${rows.length} pass, ${avg} bubbles per reply`);
if (out) save(out, { model: model.id, date: new Date().toISOString(), passed, total: rows.length, rows });
