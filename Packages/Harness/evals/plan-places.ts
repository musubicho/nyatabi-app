import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, evalMode, modeHost, model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: 'Kyoto 2026.10', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-10-20', endsOn: '2026-10-22', timeZone: 'Asia/Tokyo' };
const plan = (title: string, kind: string, startDate: string, startTime: string | null = null, endDate: string | null = null) => ({
  id: title, ledgerId: 'L1', kind, title, placeId: null, endPlaceId: null, startDate, startTime, endDate, endTime: null, timeZone: null,
  endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null, createdAt: '2026-10-01 00:00:00.000' });
const stay = plan('Kyoto', 'lodging', '2026-10-20', null, '2026-10-22');
const itinerary = [plan('Fushimi Inari Taisha', 'sight', '2026-10-20', '09:00'), plan('Nishiki Market', 'meal', '2026-10-20', '12:00'),
  plan('Kiyomizu-dera', 'sight', '2026-10-20', '15:00'), plan('Kinkaku-ji', 'sight', '2026-10-21', '15:00')];

type Case = { id: string; locale: string; message: string; plans: any[]; score: (calls: any[]) => { pass: boolean; detail: string }; ledger?: typeof ledger };

const placed = (p: any) => typeof p?.place?.name === 'string' && p.place.name.length > 0 && typeof p.place.area === 'string' && p.place.area.length > 0;
const scoreNewPlans = (expected: number) => (calls: any[]) => {
  const plans = calls.filter(c => c.name === 'propose_plans').flatMap(c => c.arguments.plans ?? []);
  const withPlace = plans.filter(placed).length;
  return { pass: plans.length >= expected && withPlace === plans.length, detail: `${withPlace}/${plans.length} plans with place+area (expected ≥ ${expected})` };
};
const scoreRelocate = (titles: string[]) => (calls: any[]) => {
  const changes = calls.filter(c => c.name === 'propose_plan_changes').flatMap(c => c.arguments.changes ?? []);
  const relocated = titles.filter(t => changes.some((c: any) => c.plan === t && c.action === 'relocate' && /kyoto|京都/i.test(`${c.place?.area ?? ''} ${c.place?.name ?? ''}`)));
  const noteOnly = changes.filter((c: any) => c.action === 'edit_note').length;
  return { pass: relocated.length === titles.length && noteOnly === 0, detail: `${relocated.length}/${titles.length} relocated with city, ${noteOnly} edit_note` };
};
const scoreHotel = (calls: any[]) => {
  const changes = calls.filter(c => c.name === 'propose_plan_changes').flatMap(c => c.arguments.changes ?? []);
  const moved = changes.some((c: any) => c.plan === 'Kyoto' && c.action === 'relocate' && /granvia/i.test(c.place?.name ?? ''));
  const booked = calls.some(c => c.name === 'propose_booking' && c.arguments.plan === 'Kyoto' && /granvia/i.test(c.arguments.booking?.place?.name ?? ''));
  const invented = calls.some(c => c.name === 'propose_booking' && c.arguments.payment);
  const idea = calls.some(c => c.name === 'propose_plans' && (c.arguments.plans ?? []).some((p: any) => /granvia/i.test(p.title) && !p.startDate));
  return { pass: (moved || booked) && !idea && !invented, detail: `stay filled with hotel place: ${moved || booked}, invented payment: ${invented}, added as idea: ${idea}` };
};

// A chain with several branches in one city: the relocate must carry the branch or street address, or the map picks the wrong shop.
const sanya = { ...ledger, id: 'L1', name: '三亚 2026.12', defaultCurrency: 'CNY', settlementCurrency: 'CNY', startsOn: '2026-12-24', endsOn: '2026-12-28', timeZone: 'Asia/Shanghai' };
const dinner = { ...plan('小白烤乳猪', 'meal', '2026-12-26', '18:30'), ledgerId: 'L1' };
const scoreBranch = (calls: any[]) => {
  const changes = calls.filter(c => c.name === 'propose_plan_changes').flatMap(c => c.arguments.changes ?? []);
  const move = changes.find((c: any) => c.plan === '小白烤乳猪' && c.action === 'relocate');
  const pinned = /外贸路\s*8/.test(move?.place?.address ?? '');
  return { pass: pinned, detail: `relocate place: ${JSON.stringify(move?.place ?? null)}` };
};

const cases: Case[] = [
  { id: 'new-en', locale: 'en-US', plans: [stay],
    message: 'Add to the plan: Oct 20 Fushimi Inari Taisha 9:00, lunch at Nishiki Market 12:00, Kiyomizu-dera 15:00.', score: scoreNewPlans(3) },
  { id: 'new-zh', locale: 'zh-CN', plans: [stay],
    message: '加行程：10月21日 9点岚山竹林，11点天龙寺，下午3点金阁寺。', score: scoreNewPlans(3) },
  { id: 'new-ja', locale: 'ja-JP', plans: [stay],
    message: '10月22日の予定を追加して：10時半に二条城、14時に京都駅。', score: scoreNewPlans(2) },
  { id: 'attach-en', locale: 'en-US', plans: [stay, ...itinerary],
    message: 'None of the plans have a location yet, so the map is empty. Please attach the real place for every plan.',
    score: scoreRelocate(itinerary.map(p => p.title)) },
  { id: 'hotel-en', locale: 'en-US', plans: [stay, ...itinerary],
    message: 'The hotel is Hotel Granvia Kyoto, check in Oct 20 15:00, check out Oct 22 10:00.', score: scoreHotel },
  { id: 'branch-zh', locale: 'zh-CN', plans: [dinner], ledger: sanya,
    message: '今晚的小白烤乳猪地点错了，不是海棠湾那家，是天涯区外贸路8号的「海味馋师·小白的东方烤乳猪（椰梦长廊外贸路店）」，帮我改过来。', score: scoreBranch },
];

const rows: any[] = [];
for (const c of cases) {
  const trip = c.ledger ?? ledger;
  const facts = { ledger: trip, exchangeRates: [], participants: [{ id: 'U1', name: 'Tester', deletedAt: null }, { id: 'U2', name: 'Aki', deletedAt: null }],
    members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: c.plans };
  const now = Date.parse('2026-10-04T20:00:00+09:00');
  const store = new MemoryStore('C1');
  store.begin('R1', c.message, undefined, now);
  const calls: any[] = []; const texts: string[] = [];
  // Cards come from repl scripts in code mode: score the proposals the store committed, in either mode.
  const committed = committedCalls(store);
  const turn = runTurn({
    store, fetch, ...modeHost(), emit: (e: any) => { if (e.type === 'message_end' && e.entry.message.role === 'assistant') for (const b of e.entry.message.content) { if (b.type === 'toolCall') calls.push(b); if (b.type === 'text') texts.push(b.text); } },
    reader: {
      ledgerFacts: async () => facts, activeLedgers: async () => [trip], ledger: async () => trip, profile: async () => ({ displayName: 'Tester' }),
      conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
      chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
    },
  }, { runId: 'R1', conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey: requireKey(),
    env: { now, locale: c.locale, timeZone: trip.timeZone, actorId: 'A1' }, recover: false, model });
  const result = await turn.result;
  const score = c.score(committed);
  rows.push({ id: c.id, ...score, committed, calls: calls.map(k => ({ name: k.name, arguments: k.arguments })), texts, status: (result as any)?.status, error: (result as any)?.error });
  console.log(`${score.pass ? 'PASS' : 'FAIL'} ${c.id}: ${score.detail}`);
}
const passed = rows.filter(r => r.pass).length;
console.log(`${passed}/${rows.length} passed (model ${model.id}, mode ${evalMode})`);
if (process.argv[2]) save(process.argv[2], { model: model.id, mode: evalMode, date: new Date().toISOString(), passed, total: rows.length, rows });
