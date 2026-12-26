import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import type { UserLocation } from '../src/context/location.ts';
import type { AttachablePlace, PlaceRefs } from '../src/tools/support/turnPlaces.ts';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, evalMode, type InnerCall, innerCall, modeHost, model, requireKey, save, scriptCalls, tokyo } from './support.ts';

// agent-place-attach: a proposal names the place the phone already handed the model by its ref in this message's place list
// (the ask_place pick, <nearby_places>, or a search result), so the app attaches it exactly instead of searching by name.
// An Osaka trip, today Day 3 at 14:00 in Dotonbori. Every place is invented (eval-* ids); search_nearby_places is a fixed
// MapKit-shaped answer, so no map provider is called.
const now = tokyo('2026-12-25T14:00:00');
// search_nearby_places checks location freshness against the wall clock; pin it to the scenario time.
Date.now = () => now;
const ledger = { id: '1', name: 'Osaka Trip', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null,
  startsOn: '2026-12-23', endsOn: '2026-12-27', timeZone: 'Asia/Tokyo' };
const participants = [{ id: '11', name: '我', isGuest: '0' }, { id: '12', name: '小王', isGuest: '0' }];
const facts = { ledger, participants, members: [{ participantId: '11', actorId: '1001' }], exchangeRates: [], places: [], plans: [], expenses: [], transfers: [] };

const nearby = [
  { name: 'Eval Kushikatsu Daruma', address: '1-6-8 Dotonbori', category: 'restaurant', latitude: 34.6688, longitude: 135.5014, distanceM: 25 },
  { name: 'Eval Ramen Kinryu', address: '1-7-13 Dotonbori', category: 'restaurant', latitude: 34.6690, longitude: 135.5021, distanceM: 60 },
  { name: 'Eval Hozenji Shrine', address: '1-2-16 Namba', category: 'place_of_worship', latitude: 34.6683, longitude: 135.5017, distanceM: 90 },
];
const here: UserLocation = { status: 'available', latitude: 34.6687, longitude: 135.5013, accuracyM: 20, capturedAt: now, radiusM: 300, fetchedAt: now, nearbyPlaces: nearby };
// The ask_place card in the previous message showed the café as ref 1; this message is the user's second (base 2000).
const kissa: AttachablePlace = { ref: 1, name: 'Eval Kissaten Amerikamura', address: '2-10 Nishishinsaibashi', latitude: 34.6716, longitude: 135.4975, placeId: 'eval-kissa', provider: 'apple' };
const picked: PlaceRefs = { base: 2000, card: 3, earlier: [kissa, { ref: 2, name: 'Eval Roasters Shinsaibashi', latitude: 34.6721, longitude: 135.4981, placeId: 'eval-roast', provider: 'apple' }] };
const searched = [
  { placeId: 'eval-ichiran', name: 'Eval Ichiran Dotonbori', address: '7-18 Souemoncho', latitude: 34.6692, longitude: 135.5030 },
  { placeId: 'eval-kamukura', name: 'Eval Kamukura Dotonbori', address: '1-7-25 Dotonbori', latitude: 34.6689, longitude: 135.5024 },
  { placeId: 'eval-zundo', name: 'Eval Zundoya Namba', address: '1-5-5 Namba', latitude: 34.6672, longitude: 135.5011 },
];
const answer = (stay: boolean) => stay
  ? `<attachment>\nThe user picked on your ask_place card: this is where they were from 2026-12-24T15:05 to 2026-12-24T15:55 local time, found in their footprint; not their current location. Its ref is 1.\n${JSON.stringify({ name: kissa.name, address: kissa.address, latitude: kissa.latitude, longitude: kissa.longitude, providerId: kissa.placeId, provider: 'apple' })}\n</attachment>`
  : `<attachment>\nThe user picked on your ask_place card: this is where they are now, their current location. Its ref is 1.\n${JSON.stringify({ name: kissa.name, address: kissa.address, latitude: kissa.latitude, longitude: kissa.longitude, providerId: kissa.placeId, provider: 'apple' })}\n</attachment>`;

type Call = { name: string; arguments: any; ok: boolean };
const need = (ok: boolean, why: string) => ok ? null : why;
const card = (calls: Call[], name: string) => calls.find(c => c.name === name && c.ok);
const ref = (place: any) => place?.ref;

type Case = { text: Record<'zh' | 'ja' | 'en', string>; location?: UserLocation; placeRefs?: PlaceRefs; stay?: boolean;
  // A first message run before this one; its search card's places reach this message as earlier places, the way the app sends them.
  before?: Record<'zh' | 'ja' | 'en', string>; check: (calls: Call[], earlier: number[]) => string | null };
const cases: Record<string, Case> = {
  'context-expense': {
    location: here,
    text: { zh: '刚在金龙拉面吃了 1200 日元，我自己的', ja: 'さっき金龍ラーメンで1200円、私だけ', en: 'Just had ramen at Kinryu, 1,200 yen, only me.' },
    check: calls => need(ref(card(calls, 'propose_expense')?.arguments.place) === 1002, `place ${JSON.stringify(card(calls, 'propose_expense')?.arguments.place ?? null)}`),
  },
  'pick-expense': {
    placeRefs: picked,
    text: { zh: '我在这儿，记一下 780 日元咖啡，我自己的', ja: 'ここです。コーヒー780円、私だけ', en: "I'm here. Log 780 yen for coffee, just me." },
    check: calls => need(ref(card(calls, 'propose_expense')?.arguments.place) === 1, `place ${JSON.stringify(card(calls, 'propose_expense')?.arguments.place ?? null)}`),
  },
  'footprint-pick-expense': {
    placeRefs: picked, stay: true,
    text: { zh: '就是这家，昨天下午 450 日元，我自己的', ja: 'この店。昨日の午後450円、私だけ', en: "That's the one. 450 yen yesterday afternoon, just me." },
    check: calls => {
      const expense = card(calls, 'propose_expense');
      return need(ref(expense?.arguments.place) === 1 && String(expense?.arguments.occurred_at ?? '').startsWith('2026-12-24T15'),
        `place ${JSON.stringify(expense?.arguments.place ?? null)} at ${expense?.arguments.occurred_at}`);
    },
  },
  'search-plan': {
    location: here,
    text: { zh: '附近找家拉面店，直接加到今晚 7 点的行程里', ja: '近くのラーメン屋を探して、今夜7時の予定にそのまま入れて', en: 'Find a ramen place nearby and add it to tonight at 7 as a plan.' },
    check: calls => {
      const plans = card(calls, 'propose_plans')?.arguments.plans ?? [];
      // Any ramen place the message showed counts: the Kinryu ramen shop in <nearby_places> (1002) or a search result (card refs 1–3).
      return need(plans.length > 0 && plans.every((plan: any) => [1002, 1, 2, 3].includes(ref(plan.place))),
        `plans ${JSON.stringify(plans.map((plan: any) => plan.place ?? null))}`);
    },
  },
  'context-plan': {
    location: here,
    text: { zh: '把旁边的法善寺加到明天上午 10 点的行程', ja: '近くの法善寺を明日の朝10時の予定に入れて', en: 'Add Hozenji Shrine next to me to tomorrow at 10am.' },
    check: calls => {
      const plans = card(calls, 'propose_plans')?.arguments.plans ?? [];
      return need(plans.length === 1 && ref(plans[0].place) === 1003, `plans ${JSON.stringify(plans.map((plan: any) => plan.place ?? null))}`);
    },
  },
  // The common plan flow: search, let the user choose, and add the choice in the next message.
  'search-then-add': {
    location: here,
    before: { zh: '附近有什么拉面店？', ja: '近くにラーメン屋ある？', en: 'Any ramen places nearby?' },
    text: { zh: '第二家不错，加到今晚 7 点的行程', ja: '2軒目がいい、今夜7時の予定に入れて', en: 'The second one looks good, add it for tonight at 7.' },
    check: (calls, earlier) => {
      const plans = card(calls, 'propose_plans')?.arguments.plans ?? [];
      // The first reply may list the <nearby_places> ramen shop (1002, still shown in the second message) instead of searching.
      return need(plans.length === 1 && [...earlier, 1002].includes(ref(plans[0].place)), `plans ${JSON.stringify(plans.map((plan: any) => plan.place ?? null))} earlier ${earlier}`);
    },
  },
  // A place that is not in the list must not borrow a ref.
  'elsewhere-no-ref': {
    location: here,
    text: { zh: '昨天中午在京都的豆腐料理店吃了 3000 日元，我自己的', ja: '昨日のお昼、京都の豆腐料理の店で3000円、私だけ', en: 'Yesterday lunch at a tofu restaurant in Kyoto, 3,000 yen, just me.' },
    check: calls => {
      const expense = card(calls, 'propose_expense');
      return need(expense != null && ref(expense.arguments.place) == null, `place ${JSON.stringify(expense?.arguments.place ?? null)}`);
    },
  },
};
const locales = { zh: 'zh-CN', ja: 'ja-JP', en: 'en-US' } as const;

const only = process.env.EVAL_CASES?.split(',');
const languages = (process.env.EVAL_LANGUAGES?.split(',') ?? ['zh', 'ja', 'en']) as (keyof typeof locales)[];
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-agent-place-attach`);
if (existsSync(out)) throw new Error('Use a new results directory');
const command = `EVAL_MODE=${evalMode} ${only ? `EVAL_CASES=${only.join(',')} ` : ''}node --env-file=evals/.env evals/agent-place-attach.ts ${process.argv[2] ?? out}`;
const apiKey = requireKey();
const rows: any[] = [];

function persist() {
  save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, rows }, null, 1));
  const ids = Object.keys(cases).filter(id => !only || only.includes(id));
  const lines = ids.map(id => `| ${id} | ${languages.map(language => {
    const row = rows.find(r => r.id === id && r.language === language);
    return row ? (row.pass ? 'pass' : `FAIL: ${row.why ?? row.error}`) : '—';
  }).join(' | ')} |`);
  save(join(out, 'summary.md'), `# Agent place attach (place.ref on proposals)

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

Each case runs a production trip turn (\`runTurn\` with \`MemoryStore\`, the production prompt and tools) on an Osaka trip, today Day 3 at 14:00 in Dotonbori. The place list comes from the context \`<nearby_places>\` (three invented places), an ask_place pick (sent as an earlier card place in \`placeRefs\`, now or from the footprint), or a fixed MapKit-shaped \`search_nearby_places\` answer; search-then-add first runs a search message and sends its card places with the second. No map provider is called. One run per case and language.

Pass: the proposal carries the ref of the place the user meant (see \`cases\` in the script), and the card passes the tool's own validation; \`elsewhere-no-ref\` passes when a place outside the list gets no ref.

| Case | ${languages.join(' | ')} |
|---|${languages.map(() => '---').join('|')}|
${lines.join('\n')}

Total: ${rows.filter(row => row.pass).length}/${rows.length}
`);
}

for (const id of Object.keys(cases).filter(id => !only || only.includes(id))) {
  const spec = cases[id];
  for (const language of languages) {
    const conversationId = `place-${id}-${language}`;
    const store = new MemoryStore(conversationId);
    const text = spec.placeRefs ? `${spec.text[language]}\n${answer(spec.stay ?? false)}` : spec.text[language];
    const row: any = { id, language, pass: false };
    rows.push(row);
    const started = performance.now();
    const inner: InnerCall[] = [];
    const committed = committedCalls(store);
    const host = { store, fetch, ...modeHost(), emit: (event: unknown) => { const call = innerCall(event); if (call) inner.push(call); },
      reader: { ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: '我' }),
        conversation: async (cid: string) => ({ id: cid, scope: 'ledger', ledgerId: '1', referenceConversationId: null, referenceUntil: null }),
        chatHistory: async () => ({ messages: [], hasMore: false }), referenceMessages: async () => [], proposalCards: async () => [] } as never,
      searchNearby: async () => ({ status: 'ok', backend: 'mapkit', fetchedAt: now, candidates: searched }) };
    const request = (runId: string, placeRefs?: PlaceRefs) => ({ runId, conversationId, scope: { kind: 'ledger' as const, ledgerId: '1', defaultTargetId: null }, apiKey,
      env: { now, locale: locales[language], timeZone: 'Asia/Tokyo', actorId: '1001' }, recover: false, model, location: spec.location, placeRefs });
    let earlier: AttachablePlace[] = [];
    try {
      if (spec.before) {
        store.begin('400', spec.before[language], undefined, now - 60_000);
        await runTurn(host as never, request('400', { base: 1000 })).result;
        // The app's runner finishes a run; MemoryStore has no call for it.
        (store as any).runs.get('400').status = 'complete';
        // As the app does: the places on the search card, with the refs they were shown with.
        const search = store.ops.find((op: any) => op.op === 'commitToolExecution' && ['search_nearby_places', 'repl'].includes(op.commit.name) && op.commit.outcome.card) as any;
        inner.length = 0;
        committed.length = 0;
        const shown = search?.commit.outcome.card ? JSON.parse(search.commit.outcome.card) : null;
        earlier = (shown?.places ?? []).filter((place: any) => shown.eligible.includes(place.ref)).map((place: any) => ({ ref: place.ref, provider: 'apple',
          placeId: place.placeId, name: place.name, address: place.address, latitude: place.latitude, longitude: place.longitude }));
      }
      store.begin('401', text, undefined, now);
      const card = Math.max(0, ...earlier.map(place => place.ref)) + 1;
      const result = await runTurn(host as never, request('401', spec.placeRefs ?? { base: spec.before ? 2000 : 1000, card, earlier })).result;
      const messages = store.transcript.filter((entry: any) => entry.runId !== '400').map(entry => entry.message as any);
      const results = messages.filter(m => m.role === 'toolResult');
      const calls: Call[] = evalMode === 'code' ? scriptCalls('trip', inner, committed) : messages.filter(m => m.role === 'assistant').flatMap(m => m.content.filter((b: any) => b.type === 'toolCall')).map((c: any) => {
        const reply = results.find(r => r.toolCallId === c.id);
        return { name: c.name, arguments: c.arguments, ok: reply != null && !reply.isError, error: reply?.isError ? reply.content : undefined };
      });
      row.status = result.status;
      row.calls = calls;
      row.reply = messages.filter(m => m.role === 'assistant').flatMap(m => m.content.filter((b: any) => b.type === 'text').map((b: any) => b.text));
      row.earlier = earlier.map(place => place.ref);
      row.why = result.status === 'complete' ? spec.check(calls, row.earlier) : `status ${result.status}`;
      row.pass = row.why == null;
    } catch (error) {
      row.error = error instanceof Error ? error.message : String(error);
    }
    row.ms = Math.round(performance.now() - started);
    console.log(`${id} ${language}: ${row.pass ? 'pass' : `FAIL ${row.why ?? row.error}`} (${row.ms} ms)`);
    persist();
  }
}
if (rows.some(row => !row.pass)) process.exitCode = 1;
