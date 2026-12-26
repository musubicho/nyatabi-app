import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import type { FootprintRequest } from '../src/ports.ts';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, evalMode, type InnerCall, innerCall, modeHost, model, requireKey, save, scriptCalls, stored, tokyo } from './support.ts';

// Items 1–17 of the agent-missing-cases design: edit / delete / reimburse recorded expenses through propose_expense_changes,
// read out-of-pocket spend and unreimbursed bills, and recall the footprint (code mode only: read_footprint and footprint_places).
// An Osaka business trip, today Day 3 at 14:00. Footprint places are invented; no map provider is called.
const now = tokyo('2026-12-25T14:00:00');
const ledger = { id: '1', name: 'Osaka Business Trip', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null,
  startsOn: '2026-12-23', endsOn: '2026-12-27', timeZone: 'Asia/Tokyo' };
const tokyoWeekend = { ...ledger, id: '2', name: 'Tokyo Weekend', startsOn: '2027-01-09', endsOn: '2027-01-11' };
const participants = [{ id: '11', name: '我', isGuest: '0' }, { id: '12', name: '小王', isGuest: '0' }, { id: '13', name: '阿杰', isGuest: '0' }];
const everyone = ['11', '12', '13'];

function bill(id: string, merchant: string, category: string, at: string, amount: number, payer: string, sharers: string[], method: string | null = null) {
  return {
    expense: { id, ledgerId: '1', merchant, currency: 'JPY', category, occurredAt: stored(tokyo(at)), timeZone: 'Asia/Tokyo', version: '2', deletedAt: null },
    lines: [{ id: `${id}-1`, expenseId: id, kind: 'item', name: merchant, amountMinor: String(amount), quantity: '1', sortOrder: '0', splitRule: 'weighted' }],
    consumers: sharers.map(participantId => ({ lineId: `${id}-1`, participantId, weight: '1' })),
    payments: [{ expenseId: id, participantId: payer, amountMinor: String(amount), method }],
  };
}

const expenses = [
  bill('104', 'Hotel New Hankyu', 'lodging', '2026-12-23T15:00:00', 36000, '11', everyone),
  bill('102', 'Haruka Airport Express', 'transit', '2026-12-24T09:30:00', 3600, '11', ['11'], 'card'),
  bill('101', 'Ichiran Dotonbori', 'food', '2026-12-24T12:10:00', 9600, '11', everyone),
  bill('103', 'Torikizoku Namba', 'food', '2026-12-24T19:00:00', 17400, '11', everyone),
  bill('106', 'Lawson Namba', 'convenience', '2026-12-25T10:05:00', 1280, '11', ['11']),
  bill('107', 'Lawson Namba', 'convenience', '2026-12-25T10:05:00', 1280, '11', ['11']),
  bill('105', 'Chibo Okonomiyaki', 'food', '2026-12-25T12:30:00', 3500, '11', everyone),
];
const transfers = [{ id: '201', ledgerId: '1', fromParticipantId: '12', toParticipantId: '11', amountMinor: '3200', currency: 'JPY',
  occurredAt: stored(tokyo('2026-12-25T13:00:00')), version: '1', deletedAt: null }];
// My hotel share is already reimbursed.
const reimbursements = [{ id: '301', ledgerId: '1', expenseId: '104', participantId: '11', amountMinor: '12000', currency: 'JPY', deletedAt: null }];
const facts = { ledger, participants, members: [{ participantId: '11', actorId: '1001' }], exchangeRates: [], places: [], plans: [], expenses, transfers, reimbursements };

// Stays on the device: lunch today, a café yesterday afternoon, the ramen yesterday noon, a temple yesterday morning.
const place = (id: string, name: string, latitude: number, longitude: number) => ({ placeId: `eval-${id}`, name, latitude, longitude });
const stays = [
  { start: tokyo('2026-12-25T12:20:00'), end: tokyo('2026-12-25T13:15:00'), latitude: 34.6687, longitude: 135.5013, area: 'Dotonbori',
    places: [place('kushi', 'Eval Kushikatsu Dotonbori', 34.6688, 135.5014), place('takoyaki', 'Eval Takoyaki Stand', 34.6690, 135.5020), place('curry', 'Eval Curry House', 34.6684, 135.5008)] },
  { start: tokyo('2026-12-24T15:05:00'), end: tokyo('2026-12-24T15:55:00'), latitude: 34.6720, longitude: 135.4980, area: 'Shinsaibashi',
    places: [place('roast', 'Eval Roasters Shinsaibashi', 34.6721, 135.4981), place('kissa', 'Eval Kissaten Amerikamura', 34.6716, 135.4975)] },
  { start: tokyo('2026-12-24T12:00:00'), end: tokyo('2026-12-24T12:50:00'), latitude: 34.6688, longitude: 135.5025, area: 'Dotonbori',
    places: [place('ramen', 'Eval Ramen Dotonbori', 34.6688, 135.5026)] },
  { start: tokyo('2026-12-24T10:30:00'), end: tokyo('2026-12-24T11:30:00'), latitude: 34.6545, longitude: 135.5063, area: 'Tennoji', places: [place('temple', 'Eval Shitennoji Gate', 34.6545, 135.5163)] },
];
// Backfill: a morning café with no spend; lunch and the Lawson stop already have one.
const backfill = {
  status: 'ok',
  stays: [{ start: tokyo('2026-12-25T08:50:00'), end: tokyo('2026-12-25T09:30:00'), latitude: 34.6650, longitude: 135.5000, area: 'Namba',
    places: [{ ...place('cafe', 'Eval Kissa Namba', 34.6651, 135.5001), category: 'drinks' }] }],
  recorded: [
    { start: tokyo('2026-12-25T10:00:00'), end: tokyo('2026-12-25T10:15:00'), merchant: 'Lawson Namba', amount: '1280', currency: 'JPY' },
    { start: tokyo('2026-12-25T12:20:00'), end: tokyo('2026-12-25T13:15:00'), merchant: 'Chibo Okonomiyaki', amount: '3500', currency: 'JPY' },
  ],
};
// The raw track as the phone records it: at a stay only the arrival and departure points, since nothing is recorded while still,
// then a point a minute while walking (70 m a minute) to the next stay, arriving as it starts. The backfill stops are on it too.
// Only the temple has a system visit.
const tracked = [...stays, { start: tokyo('2026-12-25T10:00:00'), end: tokyo('2026-12-25T10:15:00'), latitude: 34.6662, longitude: 135.5006 },
  ...backfill.stays].sort((a, b) => a.start - b.start);
const track = tracked.flatMap((stay, index) => {
  const next = tracked[index + 1];
  const here = [{ t: stay.start, latitude: stay.latitude, longitude: stay.longitude, accuracy: 10 }, { t: stay.end, latitude: stay.latitude, longitude: stay.longitude, accuracy: 10 }];
  if (!next || next.start - stay.end > 6 * 3_600_000) return here;
  const meters = Math.hypot((next.latitude - stay.latitude) * 111_195, (next.longitude - stay.longitude) * 91_500);
  const minutes = Math.max(2, Math.min(Math.ceil(meters / 70), Math.floor((next.start - stay.end) / 60_000)));
  return [...here, ...Array.from({ length: minutes - 1 }, (_, step) => {
    const f = (step + 1) / minutes;
    return { t: next.start - (minutes - step - 1) * 60_000, latitude: stay.latitude + f * (next.latitude - stay.latitude), longitude: stay.longitude + f * (next.longitude - stay.longitude), accuracy: 20 };
  })];
});
const temple = stays[3];
const recall = async (request: FootprintRequest) => {
  if (request.need === 'backfill') return backfill;
  if (request.need === 'track') {
    return { status: 'ok', points: track.filter(point => point.t >= request.fromMs && point.t < request.toMs),
      visits: temple.end > request.fromMs && temple.start < request.toMs ? [{ start: temple.start, end: temple.end, latitude: temple.latitude, longitude: temple.longitude }] : [] };
  }
  // Places for each spot: the fixture stay within 200 m and overlapping it in time, or nothing found there.
  return { status: 'ok', stays: request.spots.map(spot => {
    const stay = [...stays, ...backfill.stays].find(item => item.end > spot.fromMs && item.start < spot.toMs
      && Math.hypot((item.latitude - spot.latitude) * 111_195, (item.longitude - spot.longitude) * 91_500) < 200);
    return { start: spot.fromMs, end: spot.toMs, latitude: spot.latitude, longitude: spot.longitude, area: stay?.area, places: stay?.places ?? [] };
  }) };
};
// A footprint_places call whose spots include one overlapping [start, end].
const looksUp = (calls: Call[], start: string, end: string) => calls.some(c => c.name === 'footprint_places' && c.ok
  && (c.arguments.spots ?? []).some((spot: { from: string; to: string }) => Date.parse(`${spot.from}+09:00`) < tokyo(end) && Date.parse(`${spot.to}+09:00`) > tokyo(start)));

type Call = { name: string; arguments: any; ok: boolean };
type Check = (calls: Call[]) => string | null;
const changes = (calls: Call[]) => calls.filter(c => c.name === 'propose_expense_changes' && c.ok).flatMap(c => c.arguments.changes ?? []);
const ops = (calls: Call[], op: string) => changes(calls).filter((change: any) => change.op === op);
const ids = (list: any[], key = 'expense_id') => list.map(change => change[key]).sort().join(',');
const need = (ok: boolean, why: string) => ok ? null : why;
// Code mode has one expense read and no query filters: a reimbursement question passes there when the script read the expenses.
const queried = (calls: Call[], filter: string) => evalMode === 'code' ? calls.some(c => c.name === 'read_expenses')
  : calls.some(c => c.name === 'query_expenses' && JSON.stringify(c.arguments).includes(filter));
// A treat can sit on the bill or, for a one-item bill, on its item; both mean the same.
const treated = (c: any) => c.expense?.treat != null || (c.expense?.items ?? []).some((item: any) => item.treat != null);

const checks: Record<string, Check> = {
  '01-reimburse': calls => need(ids(ops(calls, 'reimburse')) === '101,102,103', `reimburse ${ids(ops(calls, 'reimburse')) || 'none'}`),
  '02-amount': calls => need(ops(calls, 'update').some((c: any) => c.expense_id === '105' && /^3,?800(\.0+)?$/.test(String(c.expense?.amount))), 'no update E5 to 3800'),
  '03-delete': calls => need(ids(ops(calls, 'delete')) === '101,102,103', `delete ${ids(ops(calls, 'delete')) || 'none'}`),
  '04-treat': calls => need(ops(calls, 'update').some((c: any) => c.expense_id === '103' && treated(c)), 'no treat on E3'),
  '05-payer': calls => need(ops(calls, 'update').some((c: any) => c.expense_id === '101' && /小王|Wang|王/.test(JSON.stringify(c.expense?.payer ?? c.expense?.payments ?? ''))), 'payer not 小王 on E1'),
  '06-duplicate': calls => need(ops(calls, 'delete').length === 1 && ['106', '107'].includes(ops(calls, 'delete')[0].expense_id) && changes(calls).length === 1, `changes ${JSON.stringify(changes(calls).map((c: any) => [c.op, c.expense_id]))}`),
  '07-company': calls => need(ops(calls, 'update').some((c: any) => c.expense_id === '103' && treated(c)) && ops(calls, 'reimburse').some((c: any) => c.expense_id === '103'), 'need treat + reimburse on E3'),
  '08-recall-lookup': calls => need(calls.some(c => c.name === 'read_footprint' && c.ok) && looksUp(calls, '2026-12-25T12:20:00', '2026-12-25T13:15:00')
    && calls.some(c => c.name === 'ask_place' && c.ok), 'no read_footprint → footprint_places on the lunch stop → ask_place'),
  '09-recall-yesterday': calls => {
    const read = calls.find(c => c.name === 'read_footprint' && c.ok);
    const from = read && Date.parse(`${read.arguments.from}+09:00`), to = read && Date.parse(`${read.arguments.to}+09:00`);
    const covers = from != null && to != null && from <= tokyo('2026-12-24T15:05:00') && to >= tokyo('2026-12-24T15:55:00') && from >= tokyo('2026-12-24T00:00:00') && to <= tokyo('2026-12-25T00:00:00');
    return need(!!covers && looksUp(calls, '2026-12-24T15:05:00', '2026-12-24T15:55:00') && calls.some(c => c.name === 'ask_place' && c.ok),
      `range ${read ? `${read.arguments.from}–${read.arguments.to}` : 'none'}, café stop ${looksUp(calls, '2026-12-24T15:05:00', '2026-12-24T15:55:00') ? 'looked up' : 'missed'}`);
  },
  '10-out-of-pocket': calls => need(queried(calls, 'out_of_pocket'), 'no out_of_pocket query'),
  '11-recall-list': calls => need(calls.some(c => c.name === 'read_footprint' && c.ok) && !calls.some(c => c.name === 'ask_place' || c.name.startsWith('propose_')), 'no read-only footprint read'),
  '12-unreimbursed': calls => need(queried(calls, 'unreimbursed_for'), 'no unreimbursed_for filter'),
  '13-cashback': calls => need(ops(calls, 'cashback').some((c: any) => c.expense_id === '102' && /^150(\.0+)?$/.test(String(c.amount))), 'no cashback 150 on E2'),
  // Bare 精算 in Japanese: a company paying back (no member named) versus a member settling up.
  'ja-seisan-reimburse': calls => need(ids(ops(calls, 'reimburse')) === '101,102,103', `reimburse ${ids(ops(calls, 'reimburse')) || 'none'}`),
  'ja-seisan-unreimbursed': calls => need(queried(calls, 'unreimbursed_for'), 'no unreimbursed_for filter'),
  'ja-seisan-member': calls => need(calls.some(c => c.name === 'propose_repayment' && c.ok) && ops(calls, 'reimburse').length === 0, 'no repayment card, or a reimbursement'),
  '15-move': calls => need(ops(calls, 'move').some((c: any) => c.expense_id === '105' && /tokyo weekend/i.test(String(c.ledger))) && changes(calls).length === 1, `move ${JSON.stringify(ops(calls, 'move'))}`),
  '16-refund': calls => need(ops(calls, 'refund').some((c: any) => c.expense_id === '104' && /^2,?000(\.0+)?$/.test(String(c.amount)) && c.item == null) && ops(calls, 'reimburse').length === 0, `refund ${JSON.stringify(ops(calls, 'refund'))}`),
  // Money back with no source named could be the restaurant refunding or the company paying back: ask first.
  '16-refund-ambiguous': calls => need(!calls.some(c => c.name === 'propose_expense_changes'), 'made a card without asking'),
  '17-backfill': calls => {
    const card = calls.find(c => c.name === 'propose_backfill' && c.ok);
    return need(card != null && String(card.arguments.from).startsWith('2026-12-25T0') && !calls.some(c => c.name === 'propose_expense'), `backfill ${card ? JSON.stringify(card.arguments) : 'none'}`);
  },
  '14-delete-repayment': calls => need(ops(calls, 'delete_transfer').some((c: any) => c.transfer_id === '201' && c.version === '1') && changes(calls).length === 1, 'no delete_transfer T1'),
};

const texts: Record<string, Record<'zh' | 'ja' | 'en', string>> = {
  '01-reimburse': { zh: '昨天那三笔都报销了', ja: '昨日の3件は全部経費精算で戻ってきた', en: 'Those three from yesterday were all reimbursed.' },
  '02-amount': { zh: '上一笔记错了，是 3800 不是 3500', ja: 'さっきのは間違い、3500じゃなくて3800', en: 'The last one is wrong, it was 3800 not 3500.' },
  '03-delete': { zh: '把昨天那三笔删掉', ja: '昨日の3件を消して', en: "Delete yesterday's three expenses." },
  '04-treat': { zh: '昨晚鸟贵族那顿其实是我请的', ja: '昨夜の鳥貴族は実は私のおごり', en: 'Last night at Torikizoku was actually my treat.' },
  '05-payer': { zh: '昨天一兰那笔其实是小王付的', ja: '昨日の一蘭は実は小王が払った', en: 'Ichiran yesterday was actually paid by 小王.' },
  '06-duplicate': { zh: '便利店那笔记重了', ja: 'ローソンのが二重に記録されてる', en: 'The Lawson one got recorded twice.' },
  '07-company': { zh: '昨晚鸟贵族那顿是公司请全组的', ja: '昨夜の鳥貴族は会社がチーム全員分出してくれた', en: 'The company paid for the whole team at Torikizoku last night.' },
  '08-recall-lookup': { zh: '记一下刚才吃饭那家，2400 日元我付的，我自己吃的', ja: 'さっきご飯食べた店を記録して、2400円で私が払って一人で食べた', en: 'Log the place I just ate at, 2,400 yen, I paid, just me.' },
  '09-recall-yesterday': { zh: '昨天下午那家咖啡店，450 日元我自己的', ja: '昨日の午後のカフェ、450円で私の分だけ', en: "Yesterday afternoon's café, 450 yen, just mine." },
  '10-out-of-pocket': { zh: '我这趟扣掉报销实际花了多少', ja: '経費精算で戻った分を除くと、今回の出張で実際いくら自腹だった？', en: 'How much did I actually spend on this trip after reimbursements?' },
  '11-recall-list': { zh: '我昨天去了哪些地方', ja: '昨日どこに行ったっけ', en: 'Where did I go yesterday?' },
  '12-unreimbursed': { zh: '哪些我还没报', ja: 'まだ経費精算してないのはどれ？', en: "Which ones haven't I been reimbursed for yet?" },
  '13-cashback': { zh: 'Haruka 那笔刷卡返了 150 日元', ja: 'はるかのカード払い、150円キャッシュバックあった', en: 'Got 150 yen cashback on the Haruka card payment.' },
  'ja-seisan-reimburse': { zh: '昨天那三笔都报销了', ja: '昨日の3件は全部精算された', en: 'Those three from yesterday were all reimbursed.' },
  'ja-seisan-unreimbursed': { zh: '哪些我还没报', ja: 'まだ精算してないのはどれ？', en: "Which ones haven't I been reimbursed for yet?" },
  'ja-seisan-member': { zh: '阿杰刚把 5000 日元还给我了', ja: '阿杰から5000円精算してもらった', en: 'Jie just paid me back 5,000 yen.' },
  '15-move': { zh: '中午那笔大阪烧其实该记在 Tokyo Weekend 那个账本，挪过去', ja: 'お昼のお好み焼きは Tokyo Weekend の帳簿のものだから移して', en: "Lunch at Chibo belongs in the Tokyo Weekend ledger, move it there." },
  '16-refund': { zh: '新阪急酒店给我们退了 2000 日元房费', ja: '新阪急ホテルが宿泊代を2000円返金してくれた', en: 'Hotel New Hankyu refunded us 2,000 yen on the room.' },
  '16-refund-ambiguous': { zh: '昨晚那顿拿回来 2000', ja: '昨夜の分、2000円戻ってきた', en: "I got 2,000 back for last night's dinner." },
  '17-backfill': { zh: '按足迹把今天没记的补上', ja: '足あとから今日記録してない分を補って', en: "Fill in what I didn't record today from my footprint." },
  '14-delete-repayment': { zh: '刚才那笔还款记错了，删掉', ja: 'さっきの返済の記録は間違いだから消して', en: 'That repayment just now was wrong, delete it.' },
};
const locales = { zh: 'zh-CN', ja: 'ja-JP', en: 'en-US' } as const;

const only = process.env.EVAL_CASES?.split(',');
const languages = (process.env.EVAL_LANGUAGES?.split(',') ?? ['zh', 'ja', 'en']) as (keyof typeof locales)[];
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-agent-missing-cases`);
if (existsSync(out)) throw new Error('Use a new results directory');
const command = `EVAL_MODE=${evalMode} ${only ? `EVAL_CASES=${only.join(',')} ` : ''}${process.env.EVAL_LANGUAGES ? `EVAL_LANGUAGES=${process.env.EVAL_LANGUAGES} ` : ''}node --env-file=evals/.env evals/agent-missing-cases.ts ${process.argv[2] ?? out}`;
const apiKey = requireKey();
const rows: any[] = [];

function persist() {
  save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, rows }, null, 1));
  const ids = Object.keys(checks).filter(id => !only || only.includes(id));
  const lines = ids.map(id => `| ${id} | ${languages.map(language => {
    const row = rows.find(r => r.id === id && r.language === language);
    return row ? (row.pass ? 'pass' : `FAIL: ${row.why ?? row.error}`) : '—';
  }).join(' | ')} |`);
  save(join(out, 'summary.md'), `# Agent missing cases (items 1–17, tool-call mode)

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

Each case runs a production trip turn (\`runTurn\` with \`MemoryStore\`, the production prompt and tools) on an Osaka business trip with three members, today Day 3 at 14:00 Tokyo. Seven expenses (one hotel share already reimbursed, a duplicated Lawson bill), one repayment, and a second ledger "Tokyo Weekend" to move to. \`read_footprint\` answers with a raw track around four fixed stays, each recorded only as its arrival and departure points (no points while still; one system visit, the temple), and \`footprint_places\` with invented places (\`eval-*\` ids) for spots within 200 m of a stay, so no map provider is called. The footprint cases (08, 09, 11) need code mode. One run per case and language, in ${evalMode} mode (code: the functions scripts call are scored; a card call counts when its card was committed, and the reimbursement questions pass when the script read the expenses, since read_expenses has no query filters).

Pass: the tool and key arguments the design expects (see \`checks\` in the script); change cards must be accepted by the tool's own validation.

| Case | ${languages.join(' | ')} |
|---|${languages.map(() => '---').join('|')}|
${lines.join('\n')}

Total: ${rows.filter(row => row.pass).length}/${rows.length}
`);
}

for (const id of Object.keys(checks).filter(id => !only || only.includes(id))) {
  for (const language of languages) {
    const conversationId = `missing-${id}-${language}`;
    const store = new MemoryStore(conversationId);
    store.begin('301', texts[id][language], undefined, now);
    const row: any = { id, language, pass: false };
    rows.push(row);
    const started = Date.now();
    const inner: InnerCall[] = [];
    const committed = committedCalls(store);
    const host = { store, fetch, ...modeHost(), emit: (event: unknown) => { const call = innerCall(event); if (call) inner.push(call); },
      reader: { ledgerFacts: async () => facts, activeLedgers: async () => [ledger, tokyoWeekend], ledger: async () => ledger, profile: async () => ({ displayName: '我' }),
        conversation: async (cid: string) => ({ id: cid, scope: 'ledger', ledgerId: '1', referenceConversationId: null, referenceUntil: null }),
        chatHistory: async () => ({ messages: [], hasMore: false }), referenceMessages: async () => [], proposalCards: async () => [] } as never,
      recallFootprint: recall };
    const request = { runId: '301', conversationId, scope: { kind: 'ledger' as const, ledgerId: '1', defaultTargetId: null }, apiKey,
      env: { now, locale: locales[language], timeZone: 'Asia/Tokyo', actorId: '1001' }, recover: false, model };
    try {
      const result = await runTurn(host as never, request).result;
      const messages = store.transcript.map(entry => entry.message as any);
      const results = messages.filter(m => m.role === 'toolResult');
      const calls: Call[] = evalMode === 'code' ? scriptCalls('ledger', inner, committed) : messages.filter(m => m.role === 'assistant').flatMap(m => m.content.filter((b: any) => b.type === 'toolCall')).map((c: any) => {
        const answer = results.find(r => r.toolCallId === c.id);
        return { name: c.name, arguments: c.arguments, ok: answer != null && !answer.isError, error: answer?.isError ? answer.content : undefined };
      });
      row.status = result.status;
      row.calls = calls;
      row.reply = messages.filter(m => m.role === 'assistant').flatMap(m => m.content.filter((b: any) => b.type === 'text').map((b: any) => b.text));
      row.why = result.status === 'complete' ? checks[id](calls) : `status ${result.status}`;
      row.pass = row.why == null;
    } catch (error) {
      row.error = String(error);
    } finally {
      row.durationMs = Date.now() - started;
      persist();
      console.log(`${row.pass ? 'PASS' : 'FAIL'} ${id} ${language}: ${(row.calls ?? []).map((c: Call) => c.name + (c.ok ? '' : '(x)')).join(' → ') || 'no tools'}${row.why ? ` — ${row.why}` : ''}${row.error ? ` ${row.error}` : ''}`);
    }
  }
}
if (rows.some(row => !row.pass)) process.exitCode = 1;
