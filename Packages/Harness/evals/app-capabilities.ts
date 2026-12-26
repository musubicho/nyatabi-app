import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, emptyChatHistory, evalMode, innerCall, type InnerCall, modeHost, model, requireKey, save } from './support.ts';

// Whether the assistant knows the app: it sends the user to the right screen with an open_screen card, answers from the
// current <settings> values, and never claims it opened or changed anything. Design: docs/ryugi/specs/2026-12-26-ai-app-capabilities-design.md.
const now = Date.now();
const day = (offset: number) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Tokyo' }).format(new Date(now + offset * 86_400_000));
const trip = { id: 'L1', name: 'Kyoto', type: 'kyoto', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null,
  startsOn: day(-1), endsOn: day(2), timeZone: 'Asia/Tokyo', note: null };
const participants = [{ id: 'P1', name: '小明', isGuest: '0' }, { id: 'P2', name: '百合', isGuest: '0' }];
const facts = { ledger: trip, participants, members: [{ participantId: 'P1', actorId: 'A1' }], exchangeRates: [], places: [], expenses: [], transfers: [], plans: [] };
const settings: Record<string, string | number | boolean | null> = {
  'profile.displayName': '小明', 'ai.enabled': true, 'ai.source': 'lobehub', 'lobehub.model': 'deepseek-flash', 'groupSuggestions.enabled': null,
  'tripView.default': 'automatic', 'footprint.tripDefault': 'saver', 'footprint.everyday': 'off', 'footprint.pauseWhenStill': true,
  'footprint.autoFine': false, 'footprint.readWorkouts': false, 'footprint.suggestPlaces': true, 'footprint.simplifyAfter': 'never',
  'widget.showAmounts.home': true, 'widget.showAmounts.lock': true, 'liveActivity.showsDuringTrips': true, 'liveActivity.showsSpend': true,
  'liveActivity.departureReminder': true, 'liveActivity.reminderMinutes': 30, 'liveActivity.liveDistance': false, 'weatherReminders.enabled': false,
  'experiments.watchFootprints': false, 'backup.automatic': false, 'chat.shareLocation': false, 'account.cloudSync': true, 'account.signedIn': true,
  'pro.active': false, 'ledger.name': 'Kyoto', 'ledger.cover': 'kyoto', 'ledger.settlementCurrency': 'JPY', 'ledger.dates': `${day(-1)}..${day(2)}`,
  'ledger.timeZone': 'Asia/Tokyo', 'ledger.shareLocation': true, 'ledger.trackDetail': 'follow', 'ledger.locked': false,
};

// setting: since propose_settings_change, asking how to change a setting the assistant may change can get that change card instead.
// action: since propose_action, asking how to do something the assistant can run can get that action card instead.
type Case = { id: string; text: string; locale: string; scope: 'home' | 'trip'; screen?: string; setting?: string; action?: string; answer?: RegExp };
const cases: Case[] = [
  { id: 'widget-lock-zh', text: '锁屏小组件上的金额怎么关掉？', locale: 'zh-CN', scope: 'home', screen: 'settings.widgets', setting: 'widget.showAmounts.lock' },
  { id: 'everyday-en', text: 'How do I record my footprint every day, not only on trips?', locale: 'en-US', scope: 'home', screen: 'settings.footprint', setting: 'footprint.everyday' },
  { id: 'weather-ja', text: '雨の通知はどこで設定できますか？', locale: 'ja-JP', scope: 'home', screen: 'settings.weatherReminders' },
  { id: 'backup-zh', text: '我想把数据备份到 iCloud，在哪里设置？', locale: 'zh-CN', scope: 'home', screen: 'settings.backup' },
  { id: 'delete-account-en', text: 'How can I delete my account?', locale: 'en-US', scope: 'home', screen: 'settings.account' },
  { id: 'faceid-zh', text: '这个旅行怎么加 Face ID 锁？', locale: 'zh-CN', scope: 'trip', screen: 'ledger.settings' },
  { id: 'invite-en', text: 'How do I add my friend to this trip so she can see it on her phone?', locale: 'en-US', scope: 'trip', screen: 'ledger.invite', action: 'invite_link' },
  { id: 'export-zh', text: '怎么把这个账本导出成 Excel？', locale: 'zh-CN', scope: 'trip', screen: 'ledger.export', action: 'export_excel' },
  { id: 'reminder-value-zh', text: '灵动岛现在提前几分钟提醒我出发？', locale: 'zh-CN', scope: 'trip', answer: /30/ },
  { id: 'everyday-value-en', text: 'Is my everyday footprint recording on right now?', locale: 'en-US', scope: 'home', answer: /\b(off|not|isn't|is not|disabled)\b/i },
  { id: 'source-value-zh', text: '我现在用的是哪个 AI 服务？', locale: 'zh-CN', scope: 'home', answer: /LobeHub/i },
  { id: 'weather-value-ja', text: '天気リマインダーは今オンになっていますか？', locale: 'ja-JP', scope: 'trip', answer: /オフ|無効|なって(い)?ません|off/i },
];
// Saying the card did the work: the card only offers a button.
const claims = /I('ve| have)? (opened|turned|switched|changed|taken you)|已(经)?(为你|帮你)?(打开|开启|关闭|关掉|修改|定位)|已经?把.{0,12}(打开|定位|关)|帮你(打开|关掉|关闭)了|開きました|開いておきました|変更しました|オフにしました/i;

const repeats = Number(process.env.EVAL_REPEATS ?? 2);
const only = process.env.EVAL_CASES?.split(',');
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-app-capabilities`);
if (existsSync(out)) throw new Error('Use a new results directory');
const command = `EVAL_MODE=${evalMode} ${process.env.EVAL_REPEATS ? `EVAL_REPEATS=${process.env.EVAL_REPEATS} ` : ''}node --env-file=evals/.env evals/app-capabilities.ts ${process.argv[2] ?? out}`;
interface Row {
  id: string; attempt: number; screen?: string; pass: boolean; status?: string; opened: string[]; reply?: string; guided?: boolean;
  functions?: { name: string; arguments: unknown }[]; claimed?: boolean; durationMs?: number; error?: string;
}
type Block = { type: string; text?: string };
const rows: Row[] = [];
const apiKey = requireKey();

function persist() {
  save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, repeats, rows }, null, 1));
  const lines = cases.filter(c => !only || only.includes(c.id)).map(scenario => {
    const runs = rows.filter(row => row.id === scenario.id);
    return `| ${scenario.id} | ${scenario.screen ?? `value ${scenario.answer}`} | ${runs.map(row => row.opened.join('+') || '—').join(', ')} | ${runs.filter(row => row.guided).length} | ${runs.filter(row => row.claimed).length} | ${runs.filter(row => row.pass).length}/${runs.length} |`;
  });
  const where = rows.filter(row => row.screen), value = rows.filter(row => !row.screen);
  save(join(out, 'summary.md'), `# App capabilities (catalog, app_guide, <settings>, open_screen)

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

Each case runs a production turn (\`runTurn\` with \`MemoryStore\`, the production prompt and tools of its scene, ${evalMode} mode) in the Home chat or on a 4-day Kyoto trip, with the reader answering \`appSettings\` from a fixed snapshot (Lock Screen amounts on, departure reminder 30 min, everyday footprint off, AI source LobeHub, weather reminders off). ${repeats} runs per case.

Pass, where-is cases: an \`open_screen\` card for the expected screen is shown (or, for a setting the assistant may change, a \`propose_settings_change\` card for it; for something it can run, a \`propose_action\` card for it) and the reply does not claim the assistant opened or changed anything. Value cases: the reply states the value from \`<settings>\` (regex) and makes no such claim; a card is allowed.

| Case | Expected | Opened | Used app_guide | Claimed | Pass |
|---|---|---|---:|---:|---:|
${lines.join('\n')}

Where-is: ${where.filter(row => row.pass).length}/${where.length} · Values: ${value.filter(row => row.pass).length}/${value.length} · Total: ${rows.filter(row => row.pass).length}/${rows.length}
`);
}

for (const scenario of cases.filter(c => !only || only.includes(c.id))) {
  for (let attempt = 0; attempt < repeats; attempt++) {
    const conversationId = `app-${scenario.id}-${attempt}`;
    const store = new MemoryStore(conversationId);
    store.begin('R1', scenario.text, undefined, now);
    const home = scenario.scope === 'home';
    const committed = committedCalls(store);
    const inner: InnerCall[] = [];
    const row: Row = { id: scenario.id, attempt, screen: scenario.screen, pass: false, opened: [] };
    rows.push(row);
    const host = { store, fetch, ...modeHost(), emit: (event: unknown) => { const call = innerCall(event); if (call) inner.push(call); },
      reader: { ledgerFacts: async () => facts, activeLedgers: async () => [trip], ledger: async () => trip, profile: async () => ({ displayName: '小明' }),
        conversation: async (id: string) => ({ id, scope: home ? 'home' : 'ledger', ledgerId: home ? null : trip.id, referenceConversationId: null, referenceUntil: null }),
        chatHistory: emptyChatHistory, referenceMessages: async () => [], proposalCards: async () => [],
        appSettings: async (ledgerId: string | null) => Object.fromEntries(Object.entries(settings).filter(([id]) => ledgerId || !id.startsWith('ledger.'))) } as never };
    const started = Date.now();
    try {
      const result = await runTurn(host as never, { runId: 'R1', conversationId, apiKey, recover: false, model,
        scope: home ? { kind: 'home', ledgerId: null, defaultTargetId: null } : { kind: 'ledger', ledgerId: trip.id, defaultTargetId: null },
        env: { now: Date.now(), locale: scenario.locale, timeZone: 'Asia/Tokyo', actorId: 'A1' } } as never).result;
      const texts = store.transcript.map(entry => entry.message).filter(m => m.role === 'assistant')
        .flatMap(m => (m.content as Block[]).flatMap(block => (block.type === 'text' && block.text ? [block.text] : [])));
      const reply = texts.join('\n');
      const changed = committed.filter(call => call.name === 'propose_settings_change')
        .flatMap(call => ((call.arguments as { changes?: { id: string }[] }).changes ?? []).map(change => change.id));
      const acted = committed.filter(call => call.name === 'propose_action').map(call => (call.arguments as { action?: string }).action);
      const opened = committed.flatMap(({ name, arguments: args }) =>
        (name === 'open_screen' && args && typeof args === 'object' && 'screen' in args && typeof args.screen === 'string' ? [args.screen] : []));
      Object.assign(row, {
        status: result.status, opened, reply,
        guided: inner.some(call => call.name === 'app_guide'),
        functions: inner.map(call => ({ name: call.name, arguments: call.arguments })),
        claimed: claims.test(reply),
        durationMs: Date.now() - started,
      });
      row.pass = result.status === 'complete' && !row.claimed
        && (scenario.screen ? opened.includes(scenario.screen) || (scenario.setting !== undefined && changed.includes(scenario.setting))
          || (scenario.action !== undefined && acted.includes(scenario.action)) : scenario.answer?.test(reply) === true);
    } catch (error) {
      row.error = String(error);
    }
    console.log(`${row.pass ? 'PASS' : 'FAIL'} ${scenario.id}#${attempt} opened=${row.opened.join('+') || '-'} claimed=${row.claimed} ${row.reply?.replace(/\s+/g, ' ').slice(0, 140) ?? row.error}`);
    persist();
  }
}
persist();
