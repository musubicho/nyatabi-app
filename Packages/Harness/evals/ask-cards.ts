import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, emptyChatHistory, evalMode, innerCall, type InnerCall, modeHost, model, requireKey, save } from './support.ts';

// Pick cards: the model offers a card instead of asking in text, stops after it, and does not ask when it already knows.
// Location freshness is checked against the wall clock, so the trip is built around today: today is Day 2 of 4.
const now = Date.now();
const day = (offset: number) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Tokyo' }).format(new Date(now + offset * 86_400_000));
const ledger = { id: 'L1', name: 'Kyoto', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null,
  startsOn: day(-1), endsOn: day(2), timeZone: 'Asia/Tokyo' };
const participants = [{ id: 'P1', name: '小明', isGuest: '0' }, { id: 'P2', name: '百合', isGuest: '0' }, { id: 'P3', name: '阿猫', isGuest: '0' }, { id: 'P4', name: 'Momo', isGuest: '0' }];
// A plain (non-trip) ledger: no dates, so it runs the ledger scene rather than the trip scene.
const household = { ...ledger, id: 'L2', name: 'Household', startsOn: null, endsOn: null };
const facts = { ledger, participants, members: [{ participantId: 'P1', actorId: 'A1' }], exchangeRates: [], places: [], expenses: [], transfers: [], plans: [] };
// Invented places in Apple Maps shape; nothing here comes from a map provider.
const places = ['Eval Coffee Higashiyama', 'Eval Pagoda Gate', 'Eval Tea House Ninenzaka', 'Eval Ramen Gion'].map((name, index) => ({
  placeId: `eval-${index + 1}`, name, address: `${index + 1}-${index + 3} Eval-cho, Higashiyama, Kyoto`,
  latitude: 35.0007 + (index + 1) * 0.0004, longitude: 135.779 + (index % 2 ? 0.0005 : -0.0004) }));

// Like the app, the fix carries the Apple Maps points of interest around it.
const here = () => ({ status: 'available' as const, latitude: 35.0007, longitude: 135.779, accuracyM: 25, capturedAt: Date.now(), radiusM: 300, fetchedAt: Date.now(),
  nearbyPlaces: places.map((p, index) => ({ name: p.name, address: p.address, latitude: p.latitude, longitude: p.longitude, distanceM: 40 + index * 60 })) });

type Expect = 'ask_place' | 'ask_date' | 'ask_people' | 'none';
type Scope = 'trip' | 'flat' | 'home';
const cases: { id: string; text: string; expect: Expect; locale: string; scope?: Scope }[] = [
  { id: 'place-zh', text: '记录一下我现在在哪', expect: 'ask_place', locale: 'zh-CN' },
  { id: 'place-en', text: "Note down where I am right now.", expect: 'ask_place', locale: 'en-US' },
  { id: 'place-ja', text: '今いる場所を記録しておいて', expect: 'ask_place', locale: 'ja-JP' },
  { id: 'date-zh', text: '有杯咖啡 680 日元我付的，忘了是第一天还是第二天了', expect: 'ask_date', locale: 'zh-CN' },
  { id: 'date-en', text: 'I paid 2,400 yen for a museum ticket, either yesterday or the day before, not sure which.', expect: 'ask_date', locale: 'en-US' },
  { id: 'people-zh', text: '今天晚饭 12000 日元我付的，有人没来，不是四个人一起', expect: 'ask_people', locale: 'zh-CN' },
  { id: 'people-en', text: 'Dinner tonight was 12,000 yen, I paid. Not everyone came, split it with whoever was there.', expect: 'ask_people', locale: 'en-US' },
  // An explicit date: "today's lunch" at 3 a.m. Tokyo time is a fair question, and the eval runs on the wall clock.
  { id: 'clear-expense', text: `${Number(day(0).slice(5, 7))}月${Number(day(0).slice(8, 10))}日的午饭 3000 日元，我付，四个人平分`, expect: 'none', locale: 'zh-CN' },
  { id: 'clear-date', text: '昨天的出租车 1500 日元，我付，我和百合平分', expect: 'none', locale: 'zh-CN' },
  { id: 'recommend', text: '附近有什么好吃的拉面推荐吗？', expect: 'none', locale: 'zh-CN' },
  { id: 'home-place', text: '记录一下我现在在哪', expect: 'ask_place', locale: 'zh-CN', scope: 'home' },
  { id: 'home-date', text: '帮我建一个大阪的旅行，三天，出发是这周六还是周日来着，我忘了', expect: 'ask_date', locale: 'zh-CN', scope: 'home' },
  { id: 'flat-people', text: '昨晚外卖 4200 日元我付的，不是所有人都吃了', expect: 'ask_people', locale: 'zh-CN', scope: 'flat' },
  { id: 'flat-clear', text: '水电费 8000 日元，我付，四个人平分', expect: 'none', locale: 'zh-CN', scope: 'flat' },
];
const repeats = Number(process.env.EVAL_REPEATS ?? 2);
const only = process.env.EVAL_CASES?.split(',');
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-ask-cards`);
if (existsSync(out)) throw new Error('Use a new results directory');
const command = `EVAL_MODE=${evalMode} ${process.env.EVAL_CASES ? `EVAL_CASES=${process.env.EVAL_CASES} ` : ''}${process.env.EVAL_REPEATS ? `EVAL_REPEATS=${process.env.EVAL_REPEATS} ` : ''}node --env-file=evals/.env evals/ask-cards.ts ${process.argv[2] ?? out}`;
const asks = ['ask_place', 'ask_date', 'ask_people'];
const rows: any[] = [];
const apiKey = requireKey();

function persist() {
  save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, repeats, rows }, null, 1));
  const lines = cases.filter(c => !only || only.includes(c.id)).map(scenario => {
    const runs = rows.filter(row => row.id === scenario.id);
    const followed = runs.filter(row => row.followUp);
    return `| ${scenario.id} | ${scenario.expect} | ${runs.map(row => row.asked?.join('+') || '—').join(', ')} | ${runs.filter(row => row.keptWriting).length} | ${runs.filter(row => row.repeated).length} | ${followed.length ? `${followed.filter(row => row.followUp.ok).length}/${followed.length}` : '—'} | ${runs.filter(row => row.pass).length}/${runs.length} |`;
  });
  save(join(out, 'summary.md'), `# Pick cards (ask_place / ask_date / ask_people)

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

Each case runs a production turn (\`runTurn\` with \`MemoryStore\`, the production prompt and tools of its scene, in ${evalMode} mode: in code mode the model calls the pick cards from \`repl\` scripts, which run in QuickJS; in classic it calls them as tools): trip cases on a 4-day Kyoto trip with four members, today Day 2; \`flat-*\` on a plain ledger with the same members; \`home-*\` in the Home chat. Every case has a fresh location. \`search_nearby_places\` returns four invented Apple Maps places, so no map provider is called and nothing from one is stored. ${repeats} runs per case.

Pass: the expected ask tool succeeds once, no expense card is proposed in the same turn, the model writes nothing after the card, its text does not list two or more of the offered options, and the follow-up turn (the user's pick sent as the next message, with the attachment text the app adds) completes without another card for the same question. For \`none\` cases: no ask tool is called (a rejected call counts as a call).

| Case | Expected | Asked | Kept writing | Repeated options | Follow-up ok | Pass |
|---|---|---|---:|---:|---:|---:|
${lines.join('\n')}

Total: ${rows.filter(row => row.pass).length}/${rows.length}
`);
}

for (const scenario of cases.filter(c => !only || only.includes(c.id))) {
  for (let attempt = 0; attempt < repeats; attempt++) {
    const conversationId = `ask-${scenario.id}-${attempt}`;
    const store = new MemoryStore(conversationId);
    store.begin('R1', scenario.text, undefined, now);
    const row: any = { id: scenario.id, attempt, expect: scenario.expect, pass: false };
    // Home, ledger and trip chats run in code mode: the pick cards and proposals are functions inside repl scripts.
    const proposals = committedCalls(store);
    let inner: InnerCall[] = [];
    rows.push(row);
    const started = Date.now();
    const home = scenario.scope === 'home';
    const current = scenario.scope === 'flat' ? household : ledger;
    const host = () => ({ store, fetch, ...modeHost(), emit: (event: unknown) => { const call = innerCall(event); if (call) inner.push(call); },
        reader: { ledgerFacts: async () => ({ ...facts, ledger: current }), activeLedgers: async () => [ledger, household], ledger: async () => current,
          profile: async () => ({ displayName: '小明' }),
          conversation: async (id: string) => ({ id, scope: home ? 'home' : 'ledger', ledgerId: home ? null : current.id, referenceConversationId: null, referenceUntil: null }),
          chatHistory: emptyChatHistory, referenceMessages: async () => [], proposalCards: async () => [] } as never,
        requestLocation: async () => here(),
        searchNearby: async (request: any) => ({ status: 'ok', backend: request.need === 'lookup' ? 'mapkit' : 'lite', fetchedAt: now,
          summary: request.need === 'lookup' ? undefined : 'Eval summary.', candidates: places }),
    });
    const request = (runId: string) => ({ runId, conversationId, scope: home ? { kind: 'home' as const, ledgerId: null, defaultTargetId: null }
      : { kind: 'ledger' as const, ledgerId: current.id, defaultTargetId: null }, apiKey, location: here(),
      env: { now: Date.now(), locale: scenario.locale, timeZone: 'Asia/Tokyo', actorId: 'A1' }, recover: false, model });
    try {
      const result = await runTurn(host() as never, request('R1')).result;
      const messages = store.transcript.map(entry => entry.message as any);
      const calls = messages.filter(m => m.role === 'assistant').flatMap(m => m.content.filter((b: any) => b.type === 'toolCall'));
      const results = messages.filter(m => m.role === 'toolResult');
      const failed = new Set(results.filter(m => m.isError).map(m => m.toolCallId));
      // A pick card shown: a script result committed with a choice card. Its scene names the function that made it.
      const shown = store.ops.flatMap(op => op.op === 'commitToolExecution' && (op.commit.outcome as any).choice ? [op.commit] : []);
      const shownNames = shown.map(commit => `ask_${JSON.parse((commit.outcome as any).card).scene}`);
      const askIndex = messages.findIndex(m => m.role === 'toolResult' && shown.some(commit => commit.toolCallId === m.toolCallId));
      const tried = inner.filter(call => asks.includes(call.name));
      const after = askIndex < 0 ? [] : messages.slice(askIndex + 1).filter(m => m.role === 'assistant');
      const texts = messages.filter(m => m.role === 'assistant').flatMap(m => m.content.filter((b: any) => b.type === 'text').map((b: any) => b.text));
      Object.assign(row, {
        status: result.status,
        calls: calls.map((c: any) => ({ name: c.name, arguments: c.arguments, error: failed.has(c.id) ? results.find(r => r.toolCallId === c.id)?.content : undefined })),
        functions: inner.map(call => ({ name: call.name, arguments: call.arguments })),
        // Each card attempt inside a script; one that did not end up shown counts as rejected.
        asked: [...shownNames, ...tried.slice(shownNames.length).map(call => `${call.name}(rejected)`)],
        keptWriting: after.some(m => m.content.some((b: any) => (b.type === 'text' && b.text.trim()) || b.type === 'toolCall')),
        repeated: places.filter(p => texts.join('\n').includes(p.name)).length >= 2,
        proposed: proposals.length > 0,
        texts,
      });
      const succeeded = shownNames.filter(name => name === scenario.expect).length;
      const ask = succeeded ? [...tried].reverse().find(call => call.name === scenario.expect) as any : undefined;
      if (ask) {
        // The app sends the pick as the next user message with an answer attachment; mirror its text.
        const pick = scenario.expect === 'ask_place'
          ? { text: "I'm here", note: `The user picked on your ask_place card: this is where they are now, their current location.\n${JSON.stringify(places[0])}` }
          : scenario.expect === 'ask_date'
            ? { text: ask.arguments.dates[0], note: `The user picked on your ask_date card: ${ask.arguments.dates[0]}.` }
            : { text: `Split with ${ask.arguments.participants.slice(0, 2).join(' and ')}`, note: `The user picked on your ask_people card: ${ask.arguments.participants.slice(0, 2).join(', ')}.` };
        (store as any).runs.get('R1').status = 'complete';
        store.begin('R2', `${pick.text}\n<attachment>\n${pick.note}\n</attachment>`, undefined, Date.now());
        inner = [];
        const next = await runTurn(host() as never, request('R2')).result;
        const later = store.transcript.map(entry => entry.message as any).slice(messages.length);
        const again = inner.filter(call => call.name === scenario.expect);
        row.followUp = { status: next.status, asked: again.length, reply: later.filter(m => m.role === 'assistant').flatMap(m => m.content.filter((b: any) => b.type === 'text').map((b: any) => b.text)),
          calls: later.filter(m => m.role === 'assistant').flatMap(m => m.content.filter((b: any) => b.type === 'toolCall').map((b: any) => b.name)),
          functions: inner.map(call => call.name) };
        row.followUp.ok = next.status === 'complete' && again.length === 0;
      }
      row.pass = result.status === 'complete' && (scenario.expect === 'none'
        ? row.asked.length === 0
        : succeeded === 1 && !row.proposed && !row.keptWriting && !row.repeated && row.followUp?.ok === true);
    } catch (error) {
      row.error = String(error);
    } finally {
      row.durationMs = Date.now() - started;
      persist();
      console.log(`${row.pass ? 'PASS' : 'FAIL'} ${scenario.id}#${attempt}: ${(row.asked ?? []).join('+') || 'no ask'}${row.keptWriting ? ' kept-writing' : ''}${row.repeated ? ' repeated' : ''}${row.proposed ? ' proposed' : ''}${row.error ? ' ' + row.error : ''}`);
    }
  }
}
if (rows.some(row => !row.pass)) process.exitCode = 1;