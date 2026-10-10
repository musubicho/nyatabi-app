import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const ledger = { id: 'L1', name: 'Kyoto 2026.10', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2026-10-20', endsOn: '2026-10-22', timeZone: 'Asia/Tokyo' };
const plan = (title: string, kind: string, startDate: string, startTime: string | null = null, endDate: string | null = null) => ({
  id: title, ledgerId: 'L1', kind, title, placeId: null, endPlaceId: null, startDate, startTime, endDate, endTime: null, timeZone: null,
  endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null, createdAt: '2026-10-01 00:00:00.000' });
const stay = plan('Kyoto', 'lodging', '2026-10-20', null, '2026-10-22');
const itinerary = [plan('Fushimi Inari Taisha', 'sight', '2026-10-20', '09:00'), plan('Nishiki Market', 'meal', '2026-10-20', '12:00'),
  plan('Kiyomizu-dera', 'sight', '2026-10-20', '15:00'), plan('Kinkaku-ji', 'sight', '2026-10-21', '15:00')];

type Case = { id: string; locale: string; message: string; plans: any[]; score: (calls: any[]) => { pass: boolean; detail: string } };

const placed = (p: any) => typeof p?.place?.name === 'string' && p.place.name.length > 0 && typeof p.place.area === 'string' && p.place.area.length > 0;
const scoreNewPlans = (expected: number) => (calls: any[]) => {
  const plans = calls.filter(c => c.name === 'propose_plans').flatMap(c => c.arguments.plans ?? []);
  const withPlace = plans.filter(placed).length;
  return { pass: plans.length >= expected && withPlace === plans.length, detail: `${withPlace}/${plans.length} plans with place+area (expected ≥ ${expected})` };
};
const scoreRelocate = (titles: string[]) => (calls: any[]) => {
  const changes = calls.filter(c => c.name === 'propose_plan_changes').flatMap(c => c.arguments.changes ?? []);
  const relocated = titles.filter(t => changes.some((c: any) => c.plan === t && c.action === 'relocate' && /kyoto|京都/i.test(c.location ?? '')));
  const noteOnly = changes.filter((c: any) => c.action === 'edit_note').length;
  return { pass: relocated.length === titles.length && noteOnly === 0, detail: `${relocated.length}/${titles.length} relocated with city, ${noteOnly} edit_note` };
};
const scoreHotel = (calls: any[]) => {
  const changes = calls.filter(c => c.name === 'propose_plan_changes').flatMap(c => c.arguments.changes ?? []);
  const moved = changes.some((c: any) => c.plan === 'Kyoto' && c.action === 'relocate' && /granvia/i.test(c.location ?? ''));
  const booked = calls.some(c => c.name === 'propose_booking' && c.arguments.plan === 'Kyoto' && /granvia/i.test(c.arguments.booking?.place?.name ?? ''));
  const invented = calls.some(c => c.name === 'propose_booking' && c.arguments.payment);
  const idea = calls.some(c => c.name === 'propose_plans' && (c.arguments.plans ?? []).some((p: any) => /granvia/i.test(p.title) && !p.startDate));
  return { pass: (moved || booked) && !idea && !invented, detail: `stay filled with hotel place: ${moved || booked}, invented payment: ${invented}, added as idea: ${idea}` };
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
];

const rows: any[] = [];
for (const c of cases) {
  const facts = { ledger, exchangeRates: [], participants: [{ id: 'U1', name: 'Tester', deletedAt: null }, { id: 'U2', name: 'Aki', deletedAt: null }],
    members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: c.plans };
  const now = Date.parse('2026-10-04T20:00:00+09:00');
  const store = new MemoryStore('C1');
  store.begin('R1', c.message, undefined, now);
  const calls: any[] = []; const texts: string[] = [];
  const turn = runTurn({
    store, fetch, emit: (e: any) => { if (e.type === 'message_end' && e.entry.message.role === 'assistant') for (const b of e.entry.message.content) { if (b.type === 'toolCall') calls.push(b); if (b.type === 'text') texts.push(b.text); } },
    reader: {
      ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: 'Tester' }),
      conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
      pendingReceiptIds: async () => [], receipt: async () => null, chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
    },
  }, { runId: 'R1', conversationId: 'C1', scope: { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, apiKey: requireKey(),
    env: { now, locale: c.locale, timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false, model });
  const result = await turn.result;
  const score = c.score(calls);
  rows.push({ id: c.id, ...score, calls: calls.map(k => ({ name: k.name, arguments: k.arguments })), texts, status: (result as any)?.status, error: (result as any)?.error });
  console.log(`${score.pass ? 'PASS' : 'FAIL'} ${c.id}: ${score.detail}`);
}
const passed = rows.filter(r => r.pass).length;
console.log(`${passed}/${rows.length} passed (model ${model.id})`);
if (process.argv[2]) save(process.argv[2], { model: model.id, date: new Date().toISOString(), passed, total: rows.length, rows });
