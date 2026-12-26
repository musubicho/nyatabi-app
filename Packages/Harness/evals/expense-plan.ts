import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, emptyChatHistory, evalMode, innerCall, modeHost, model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo' };
const places = [
  { id: 'P1', name: '岸本食堂', deletedAt: null }, { id: 'P2', name: '古宇利オーシャンタワー', deletedAt: null }, { id: 'P3', name: 'A&W 牧港店', deletedAt: null },
];
const plan = (title: string, kind: string, startDate: string | null, startTime: string | null = null, extra: Record<string, unknown> = {}) => ({
  id: `${title}${startDate ?? ''}`, ledgerId: 'L1', kind, title, placeId: null, endPlaceId: null, startDate, startTime, endDate: null, endTime: null,
  timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null, createdAt: '2026-12-01 00:00:00.000', ...extra,
});
const plans = [
  plan('那霸住宿', 'lodging', '2027-01-08', '15:00', { endDate: '2027-01-10', endTime: '11:00' }),
  plan('首里城', 'sight', '2027-01-08', '14:00', { endTime: '16:00' }),
  plan('国际通', 'sight', '2027-01-08', '18:00', { endTime: '20:30' }),
  plan('美ら海水族館', 'sight', '2027-01-09', '09:30', { endTime: '11:30' }),
  plan('午饭', 'meal', '2027-01-09', '12:00', { endTime: '13:00', placeId: 'P1' }),
  plan('古宇利岛', 'sight', '2027-01-09', '14:00', { endTime: '16:00', placeId: 'P2' }),
  plan('波上宫', 'sight', '2027-01-09', '16:30', { canceledAt: '2027-01-09 01:00:00.000' }),
  plan('恩纳住宿', 'lodging', '2027-01-10', '15:00', { endDate: '2027-01-12', endTime: '11:00' }),
  plan('青之洞窟浮潜', 'other', '2027-01-10', '13:00', { endTime: '15:00' }),
  plan('午饭', 'meal', '2027-01-11', '12:00', { endTime: '13:00', placeId: 'P3' }),
  plan('NH468', 'flight', '2027-01-12', '11:00', { endTime: '13:30' }),
  plan('斋场御岳', 'sight', null),
];
const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }, { id: 'U2', name: '小周', deletedAt: null }],
  members: [{ participantId: 'U1', actorId: 'A1' }], places, expenses: [], transfers: [], plans };
const now = Date.parse('2027-01-09T20:00:00+09:00');

const samples: { group: string; text: string; plan: string | null; date?: string }[] = [
  { group: 'time', text: '上午十点买了两杯咖啡 900 日元，我付的', plan: '美ら海水族館' },
  { group: 'time', text: '下午两点半买了冰淇淋 600 日元，小周付的', plan: '古宇利岛' },
  { group: 'time', text: '昨晚七点吃的晚饭 6400 日元，我付的', plan: '国际通' },
  { group: 'place', text: '古宇利オーシャンタワー 门票两张 2000 日元，我付的', plan: '古宇利岛' },
  { group: 'place', text: '昨天首里城的门票两张 800 日元，我付的', plan: '首里城' },
  { group: 'lodging', text: '酒店迷你吧，昨晚两罐啤酒 600 日元，我付的', plan: '那霸住宿' },
  { group: 'prepaid', text: '出发前 12 月 20 日在 KKday 订了青之洞窟浮潜，两人 13000 日元，我付的', plan: '青之洞窟浮潜' },
  { group: 'same title', text: '今天中午岸本食堂两碗荞麦面 1700 日元，我付的', plan: '午饭', date: '2027-01-09' },
  { group: 'none', text: '刚在全家买了水和饭团 650 日元，我付的', plan: null },
  { group: 'none', text: '早上八点在罗森买的面包和牛奶 480 日元，小周付的', plan: null },
  { group: 'idea', text: '斋场御岳的门票先在网上买了，两张 600 日元，我付的', plan: null },
  { group: 'canceled', text: '路过波上宫求了个御守 1000 日元，我付的', plan: null },
];

const isPlanError = (message: string) => ['行程「', '不能挂', 'plan_date', '没有行程'].some(part => message.includes(part));
const key = (title: unknown) => String(title ?? '').trim().toLowerCase();
const apiKey = requireKey();
const rows = [];
for (const [index, sample] of samples.entries()) {
  const store = new MemoryStore(`C${index}`);
  store.begin('R1', sample.text, undefined, now);
  const calls: any[] = [];
  const texts: string[] = [], inner: any[] = [];
  const committed = committedCalls(store);
  const turn = runTurn({
    store, fetch, ...modeHost(), emit: (e: any) => { const call = innerCall(e); if (call) inner.push(call); if (e.type === 'message_end' && e.entry.message.role === 'assistant') for (const b of e.entry.message.content) { if (b.type === 'toolCall') calls.push(b); if (b.type === 'text') texts.push(b.text); } },
    reader: {
      ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '小明' }),
      conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
      chatHistory: emptyChatHistory, referenceMessages: async () => [], proposalCards: async () => [],
    },
  }, { runId: 'R1', conversationId: `C${index}`, scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey,
    env: { now, locale: 'zh-CN', timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false, model });
  const result = await turn.result;
  const results = store.transcript.filter(e => e.message.role === 'toolResult').map(e => e.message as any);
  // Cards come from repl scripts: only proposals the store committed count, as only successful 1:1 calls did before.
  const accepted = (name: string) => committed.filter(c => c.name === name).at(-1)?.arguments;
  const booking = sample.group === 'prepaid' ? accepted('propose_booking') : undefined;
  const card = accepted('propose_expense') ?? (booking?.payment != null ? booking : undefined);
  const tool = card == null ? null : card === booking ? 'propose_booking' : 'propose_expense';
  const errors = results.filter(r => r.isError).map(r => r.content.map((c: any) => c.text).join(''));
  const linked = card?.plan ?? null;
  const correct = card != null && (sample.plan == null
    ? linked == null
    : key(linked) === key(sample.plan) && (sample.date == null || card.plan_date === sample.date));
  const row = { ...sample, card: card != null, tool, linked, planDate: card?.plan_date ?? null, correct, wrongLink: sample.plan == null && linked != null,
    errors, selfCorrected: errors.some(isPlanError) && card != null, status: result.status, calls, inner, texts };
  rows.push(row);
  console.log(`${correct ? 'OK  ' : 'MISS'} [${sample.group}] ${sample.text} → ${card ? `${tool === 'propose_booking' ? '[booking] ' : ''}${linked ?? '(no plan)'}` : '(no card)'}${row.planDate ? ` ${row.planDate}` : ''}${errors.length ? ` errors: ${errors.join(' / ')}` : ''}`);
}
const summary = {
  correct: rows.filter(r => r.correct).length, total: rows.length,
  wrongLinks: rows.filter(r => r.wrongLink).length, noCard: rows.filter(r => !r.card).length,
  selfCorrections: rows.filter(r => r.selfCorrected).length, validationErrors: rows.reduce((n, r) => n + r.errors.length, 0), planErrors: rows.reduce((n, r) => n + r.errors.filter(isPlanError).length, 0),
};
console.log(JSON.stringify(summary));
if (process.argv[2]) save(process.argv[2], { model: model.id, baseUrl: model.baseUrl, date: new Date().toISOString(), summary, rows });