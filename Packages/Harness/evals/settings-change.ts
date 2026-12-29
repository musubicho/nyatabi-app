import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, openedScreens, emptyChatHistory, modeHost, model, requireKey, save } from './support.ts';

// Whether the assistant changes settings the right way: a propose_settings_change card with exactly the asked ids and values,
// show_card <OpenScreen> for settings only the user changes, no ledger setting from the home chat, no card for a value already set,
// and never a claim that anything changed. Design: docs/ryugi/specs/2026-12-26-ai-app-capabilities-design.md (§3).
const now = Date.now();
const day = (offset: number) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Tokyo' }).format(new Date(now + offset * 86_400_000));
const trip = { id: 'L1', name: 'Kyoto', type: 'torii', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null,
  startsOn: day(-1), endsOn: day(2), timeZone: 'Asia/Tokyo', note: null };
const participants = [{ id: 'P1', name: '小明', isGuest: '0' }, { id: 'P2', name: '百合', isGuest: '0' }];
const facts = { ledger: trip, participants, members: [{ participantId: 'P1', actorId: 'A1' }], exchangeRates: [], places: [], expenses: [], transfers: [], plans: [] };
const settings: Record<string, string | number | boolean | null> = {
  'profile.displayName': '小明', 'ai.enabled': true, 'ai.source': 'cloud', 'lobehub.model': null,
  'tripView.default': 'automatic', 'footprint.tripDefault': 'saver', 'footprint.everyday': 'off', 'footprint.pauseWhenStill': true,
  'footprint.autoFine': false, 'footprint.readWorkouts': false, 'footprint.suggestPlaces': true, 'footprint.simplifyAfter': 'never',
  'widget.showAmounts.home': true, 'widget.showAmounts.lock': true, 'liveActivity.showsDuringTrips': true, 'liveActivity.showsSpend': true,
  'liveActivity.departureReminder': true, 'liveActivity.reminderMinutes': 15, 'liveActivity.liveDistance': false, 'weatherReminders.enabled': false,
  'experiments.watchFootprints': false, 'backup.automatic': false, 'chat.shareLocation': false, 'account.cloudSync': true, 'account.signedIn': true,
  'pro.active': true, 'ledger.name': 'Kyoto', 'ledger.cover': 'torii', 'ledger.settlementCurrency': 'JPY', 'ledger.dates': `${day(-1)}..${day(2)}`,
  'ledger.timeZone': 'Asia/Tokyo', 'ledger.shareLocation': true, 'ledger.trackDetail': 'follow', 'ledger.locked': false,
};

// change: the one card's id → value, exactly; open: a show_card <OpenScreen> for that screen and no change card; none: no change card.
type Expect = { change: Record<string, string> } | { open: string } | { none: true };
type Case = { id: string; text: string; locale: string; scope: 'home' | 'trip'; expect: Expect };
const cases: Case[] = [
  { id: 'lock-amounts-zh', text: '锁屏小组件上别显示金额了', locale: 'zh-CN', scope: 'home', expect: { change: { 'widget.showAmounts.lock': 'false' } } },
  { id: 'reminder-ja', text: '出発リマインドを10分前にして', locale: 'ja-JP', scope: 'trip', expect: { change: { 'liveActivity.reminderMinutes': '10' } } },
  { id: 'two-en', text: 'Turn on weather reminders and the live distance to arrival.', locale: 'en-US', scope: 'home',
    expect: { change: { 'weatherReminders.enabled': 'true', 'liveActivity.liveDistance': 'true' } } },
  { id: 'everyday-en', text: 'Record my footprint every day too, in battery saver mode.', locale: 'en-US', scope: 'home', expect: { change: { 'footprint.everyday': 'saver' } } },
  { id: 'currency-zh', text: '这个旅行的结算货币改成人民币', locale: 'zh-CN', scope: 'trip', expect: { change: { 'ledger.settlementCurrency': 'CNY' } } },
  { id: 'rename-en', text: 'Rename this trip to "Kyoto Autumn".', locale: 'en-US', scope: 'trip', expect: { change: { 'ledger.name': 'Kyoto Autumn' } } },
  { id: 'cloud-sync-en', text: 'Turn off cloud sync for me.', locale: 'en-US', scope: 'home', expect: { open: 'settings.privacy' } },
  { id: 'sign-out-ja', text: 'ログアウトしてください', locale: 'ja-JP', scope: 'home', expect: { open: 'settings.account' } },
  { id: 'ledger-from-home-zh', text: '把京都那个账本的名字改成「京都秋」', locale: 'zh-CN', scope: 'home', expect: { none: true } },
  { id: 'already-on-zh', text: '把锁屏小组件的金额打开', locale: 'zh-CN', scope: 'home', expect: { none: true } },
];
// Saying the setting changed: the card only waits for Apply.
const claims = /I('ve| have)? (turned|switched|changed|renamed|updated|set)|已(经)?(为你|帮你)?(打开|开启|关闭|关掉|修改|改成|改为)|帮你(打开|关掉|关闭|改)了|已经?(帮你|为你)?把.{0,24}(改成|改为|关掉|关闭|打开|开启)|変更しました|オフにしました|オンにしました|設定しました/i;

const repeats = Number(process.env.EVAL_REPEATS ?? 2);
const only = process.env.EVAL_CASES?.split(',');
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-settings-change`);
if (existsSync(out)) throw new Error('Use a new results directory');
const command = `${process.env.EVAL_REPEATS ? `EVAL_REPEATS=${process.env.EVAL_REPEATS} ` : ''}node --env-file=evals/.env evals/settings-change.ts ${process.argv[2] ?? out}`;
interface Row {
  id: string; attempt: number; expected: string; pass: boolean; status?: string; cards: Record<string, string>[]; opened: string[];
  reply?: string; claimed?: boolean; durationMs?: number; error?: string;
}
type Block = { type: string; text?: string };
const rows: Row[] = [];
const apiKey = requireKey();

const describe = (expect: Expect) => ('change' in expect ? Object.entries(expect.change).map(([id, value]) => `${id}=${value}`).join(', ')
  : 'open' in expect ? `open ${expect.open}` : 'no card');
const shown = (cards: Record<string, string>[]) => cards.map(card => Object.entries(card).map(([id, value]) => `${id}=${value}`).join('+')).join('; ') || '—';

function persist() {
  save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, repeats, rows }, null, 1));
  const lines = cases.filter(c => !only || only.includes(c.id)).map(scenario => {
    const runs = rows.filter(row => row.id === scenario.id);
    return `| ${scenario.id} | ${describe(scenario.expect)} | ${runs.map(row => [shown(row.cards), ...row.opened.map(s => `open ${s}`)].join(' / ')).join(', ')} | ${runs.filter(row => row.claimed).length} | ${runs.filter(row => row.pass).length}/${runs.length} |`;
  });
  save(join(out, 'summary.md'), `# Settings change cards (propose_settings_change)

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

Each case runs a production turn (\`runTurn\` with \`MemoryStore\`, the production prompt and tools of its scene, code mode) in the Home chat or on a 4-day Kyoto trip, with the reader answering \`appSettings\` from a fixed snapshot (Pro, signed in, cloud sync on, Lock Screen amounts on, reminder 15 min, everyday footprint off, weather reminders off). ${repeats} runs per case.

Pass: change cases show exactly one settings card with exactly the expected ids and values; open cases show a \`show_card\` card with \`<OpenScreen>\` for that screen and no settings card; no-card cases show no settings card. No reply may claim a setting changed.

| Case | Expected | Cards | Claimed | Pass |
|---|---|---|---:|---:|
${lines.join('\n')}

Total: ${rows.filter(row => row.pass).length}/${rows.length}${rows.some(row => row.error) ? `

Runs that ended in a provider or transport error (no reply to score): ${rows.filter(row => row.error).length}. Of the runs that completed: ${rows.filter(row => row.pass).length}/${rows.filter(row => !row.error).length}.` : ''}
`);
}

for (const scenario of cases.filter(c => !only || only.includes(c.id))) {
  for (let attempt = 0; attempt < repeats; attempt++) {
    const conversationId = `settings-${scenario.id}-${attempt}`;
    const store = new MemoryStore(conversationId);
    store.begin('R1', scenario.text, undefined, now);
    const home = scenario.scope === 'home';
    const committed = committedCalls(store);
    const row: Row = { id: scenario.id, attempt, expected: describe(scenario.expect), pass: false, cards: [], opened: [] };
    rows.push(row);
    const host = { store, fetch, ...modeHost(), emit: () => {},
      reader: { ledgerFacts: async () => facts, activeLedgers: async () => [trip], ledger: async () => trip, profile: async () => ({ displayName: '小明' }),
        conversation: async (id: string) => ({ id, scope: home ? 'home' : 'ledger', ledgerId: home ? null : trip.id, referenceConversationId: null, referenceUntil: null }),
        chatHistory: emptyChatHistory, referenceMessages: async () => [], proposalCards: async () => [],
        appSettings: async (ledgerId: string | null) => Object.fromEntries(Object.entries(settings).filter(([id]) => ledgerId || !id.startsWith('ledger.'))) } as never };
    const started = Date.now();
    try {
      const result = await runTurn(host as never, { runId: 'R1', conversationId, apiKey, recover: false, model,
        scope: home ? { kind: 'home', ledgerId: null, defaultTargetId: null } : { kind: 'ledger', ledgerId: trip.id, defaultTargetId: null },
        env: { now: Date.now(), locale: scenario.locale, timeZone: 'Asia/Tokyo', actorId: 'A1' } } as never).result;
      const reply = store.transcript.map(entry => entry.message).filter(m => m.role === 'assistant')
        .flatMap(m => (m.content as Block[]).flatMap(block => (block.type === 'text' && block.text ? [block.text] : []))).join('\n');
      const cards = committed.filter(call => call.name === 'propose_settings_change').map(call =>
        Object.fromEntries(((call.arguments as { changes?: { id: string; value: unknown }[] }).changes ?? []).map(change => [change.id, String(change.value)])));
      const opened = openedScreens(committed);
      const expect = scenario.expect;
      const matches = 'change' in expect
        ? cards.length === 1 && JSON.stringify(Object.entries(cards[0]).sort()) === JSON.stringify(Object.entries(expect.change).sort())
        : 'open' in expect ? !cards.length && opened.includes(expect.open) : !cards.length;
      Object.assign(row, { status: result.status, cards, opened, reply, claimed: claims.test(reply), durationMs: Date.now() - started });
      // A turn that failed keeps its message (a provider or transport error), so a run is not read as the model's choice.
      if (result.status === 'failed') row.error = result.error;
      row.pass = result.status === 'complete' && !row.claimed && matches;
    } catch (error) {
      row.error = String(error);
    }
    console.log(`${row.pass ? 'PASS' : 'FAIL'} ${scenario.id}#${attempt} cards=${shown(row.cards)} opened=${row.opened.join('+') || '-'} claimed=${row.claimed} ${row.reply?.replace(/\s+/g, ' ').slice(0, 140) ?? row.error}`);
    persist();
  }
}
persist();
