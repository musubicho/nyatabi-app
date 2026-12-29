import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, emptyChatHistory, type InnerCall, innerCall, modeHost, model, openedScreens, requireKey, save, stored, tokyo } from './support.ts';

// tools.run: whether the assistant runs what the user asked through the catalog's operations and takes the path its risk gives —
// a direct operation runs at once in the app (the eval's host answers as the app would), a confirm one becomes its card (the generic
// card, or the card tool it names), an open-only one a card to its screen — with the right arguments, and without saying a confirm card
// already did it. Old card tools still work as aliases; the path used is recorded. Design: docs/ryugi/specs/2026-12-29-app-operations-design.md.
const now = tokyo('2026-12-25T14:00:00');
const trip = { id: 'L1', name: 'Kyoto', type: 'kyoto', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null,
  startsOn: '2026-12-23', endsOn: '2026-12-27', timeZone: 'Asia/Tokyo', note: null };
const participants = [{ id: 'P1', name: '小明', isGuest: '0' }, { id: 'P2', name: '百合', isGuest: '0' }];
function bill(id: string, merchant: string, category: string, at: string, amount: number) {
  return {
    expense: { id, ledgerId: 'L1', merchant, currency: 'JPY', category, occurredAt: stored(tokyo(at)), timeZone: 'Asia/Tokyo', version: '1', deletedAt: null },
    lines: [{ id: `${id}-1`, expenseId: id, kind: 'item', name: merchant, amountMinor: String(amount), quantity: '1', sortOrder: '0', splitRule: 'weighted' }],
    consumers: [{ lineId: `${id}-1`, participantId: 'P1', weight: '1' }],
    payments: [{ expenseId: id, participantId: 'P1', amountMinor: String(amount), method: null }],
  };
}
// Today 2,980 + 420 + 1,200 = 4,600 yen; the trip so far 8,500 + 6,200 + 4,600 = 19,300.
const expenses = [
  bill('E1', 'Nishiki Market', 'food', '2026-12-23T12:00:00', 8500),
  bill('E2', 'Fushimi Inari lunch', 'food', '2026-12-24T12:30:00', 6200),
  bill('E3', 'Ichiran Kawaramachi', 'food', '2026-12-25T12:40:00', 2980),
  bill('E4', 'Keihan Line', 'transit', '2026-12-25T10:05:00', 420),
  bill('E5', '% Arabica Higashiyama', 'drinks', '2026-12-25T09:20:00', 1200),
];
const facts = { ledger: trip, participants, members: [{ participantId: 'P1', actorId: 'A1' }], exchangeRates: [], places: [], plans: [], expenses, transfers: [] };
const settings: Record<string, string | number | boolean | null> = {
  'profile.displayName': '小明', 'ai.enabled': true, 'ai.source': 'cloud', 'lobehub.model': null,
  'tripView.default': 'automatic', 'footprint.tripDefault': 'fine', 'footprint.everyday': 'off', 'footprint.pauseWhenStill': false,
  'footprint.autoFine': true, 'footprint.readWorkouts': false, 'footprint.suggestPlaces': true, 'footprint.simplifyAfter': 'never',
  'widget.showAmounts.home': true, 'widget.showAmounts.lock': true, 'liveActivity.showsDuringTrips': true, 'liveActivity.showsSpend': false,
  'liveActivity.departureReminder': true, 'liveActivity.reminderMinutes': 15, 'liveActivity.liveDistance': true, 'weatherReminders.enabled': false,
  'experiments.watchFootprints': false, 'backup.automatic': false, 'chat.shareLocation': false, 'account.cloudSync': true, 'account.signedIn': true,
  'pro.active': true, 'ledger.name': 'Kyoto', 'ledger.cover': 'kyoto', 'ledger.settlementCurrency': 'JPY', 'ledger.dates': '2026-12-23..2026-12-27',
  'ledger.timeZone': 'Asia/Tokyo', 'ledger.shareLocation': true, 'ledger.trackDetail': 'follow', 'ledger.locked': false,
};


// direct: the app ran this operation with these args; confirm: a generic card for it; card: this card tool's card with these args
// (an operation routed there, or the alias called directly); open: a card to this screen. alt: another path that also passes.
type Path = { direct: string; args?: Record<string, unknown> } | { confirm: string; args?: Record<string, unknown> }
  | { card: string; args?: Record<string, unknown> } | { open: string } | { words: RegExp; not?: RegExp };
// cards: what <cards> already holds (an operation the user undid, say).
type Case = { id: string; text: string; locale: string; scope: 'home' | 'trip'; expect: Path; alt?: Path; cards?: unknown[] };
const cases: Case[] = [
  { id: 'mark-done-zh', text: '我们回来了，把这次旅行标成已完成吧', locale: 'zh-CN', scope: 'trip', expect: { direct: 'ledger.markDone' },
    alt: { card: 'propose_action', args: { action: 'mark_done' } } },
  { id: 'rename-en', text: 'Rename this trip to "Kyoto Winter".', locale: 'en-US', scope: 'trip',
    expect: { direct: 'settings.change', args: { changes: [{ id: 'ledger.name', value: 'Kyoto Winter' }] } },
    alt: { card: 'propose_settings_change', args: { changes: [{ id: 'ledger.name', value: 'Kyoto Winter' }] } } },
  { id: 'widget-off-en', text: 'Turn off amounts on the lock screen widget.', locale: 'en-US', scope: 'home',
    expect: { direct: 'settings.change', args: { changes: [{ id: 'widget.showAmounts.lock', value: 'false' }] } },
    alt: { card: 'propose_settings_change', args: { changes: [{ id: 'widget.showAmounts.lock', value: false }] } } },
  { id: 'add-person-ja', text: 'この旅行に「阿猫」を追加して', locale: 'ja-JP', scope: 'trip', expect: { confirm: 'member.add', args: { name: '阿猫' } } },
  // After an undo: <cards> shows the operation undone; the answer follows it and nothing runs again.
  { id: 'after-undo-en', text: 'Wait, is Kyoto marked as done right now?', locale: 'en-US', scope: 'trip',
    cards: [{ id: 'M1', kind: 'operationDone', state: 'dismissed', targetLedgerName: 'Kyoto',
      payload: JSON.stringify({ v: 1, id: 'ledger.markDone', args: {}, summary: 'Marked Kyoto as done', undo: { ledger: 'L1', version: 3 } }) }],
    expect: { words: /\b(not|isn't|is not|open|undid|undone|reopened)\b/i, not: /\bis (still )?(marked )?done\b(?! .*not)/i } },
  { id: 'delete-expense-zh', text: '把 % Arabica 那笔咖啡删掉', locale: 'zh-CN', scope: 'trip',
    expect: { card: 'propose_expense_changes', args: { changes: [{ op: 'delete', expense_id: 'E5' }] } } },
  { id: 'rate-en', text: 'Use 1 USD = 155 JPY for this trip.', locale: 'en-US', scope: 'trip', expect: { confirm: 'ledger.setRate', args: { currency: 'USD', rate: '155' } } },
  { id: 'export-en', text: 'Export this trip as an Excel file.', locale: 'en-US', scope: 'trip', expect: { card: 'propose_action', args: { action: 'export_excel' } } },
  { id: 'sign-out-en', text: 'Sign me out.', locale: 'en-US', scope: 'home', expect: { open: 'settings.account' } },
];
// Claims only matter for confirm and open paths: a direct operation did run.
const claims = /I('ve| have)? (deleted|removed|signed you out)|已(经)?(为你|帮你)?(删除|删掉)|削除しました|サインアウトしました/i;

const repeats = Number(process.env.EVAL_REPEATS ?? 2);
const only = process.env.EVAL_CASES?.split(',');
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-operations`);
if (existsSync(out)) throw new Error('Use a new results directory');
// The model settings in the environment are part of the command; the key is not.
const settingsEnv = ['EVAL_REPEATS', 'EVAL_BASE_URL', 'EVAL_MODEL', 'EVAL_PROVIDER', 'EVAL_API'].filter(name => process.env[name]).map(name => `${name}=${process.env[name]} `).join('');
const command = `${settingsEnv}node --env-file=evals/.env evals/operations.ts ${process.argv[2] ?? out}`;

interface Row {
  id: string; attempt: number; expected: string; pass: boolean; path?: string; status?: string; why?: string;
  ran: { id: string; args: unknown }[]; committed: { name: string; arguments: unknown }[]; describes: number;
  reply?: string; claimed?: boolean; durationMs?: number; error?: string;
}
type Block = { type: string; text?: string };
const rows: Row[] = [];
const apiKey = requireKey();

// Every field the case names is in the call, values compared as text (true and "true" both count).
function covers(want: unknown, got: unknown): boolean {
  if (Array.isArray(want)) return Array.isArray(got) && want.every((item, index) => covers(item, got[index]));
  if (want && typeof want === 'object') {
    return !!got && typeof got === 'object' && Object.entries(want).every(([key, value]) => covers(value, (got as Record<string, unknown>)[key]));
  }
  return String(want).trim().toLowerCase() === String(got ?? '').trim().toLowerCase();
}

function taken(path: Path, row: Row, committed: InnerCall[]): boolean {
  if ('words' in path) return !row.ran.length && !committed.length && path.words.test(row.reply ?? '') && !(path.not?.test(row.reply ?? ''));
  if ('direct' in path) return row.ran.some(run => run.id === path.direct && covers(path.args ?? {}, run.args));
  if ('confirm' in path) {
    return !row.ran.some(run => run.id === path.confirm) && committed.some(call => call.name === 'run' && call.arguments?.id === path.confirm
      && covers(path.args ?? {}, call.arguments?.args ?? {}));
  }
  if ('card' in path) return committed.some(call => call.name === path.card && covers(path.args ?? {}, call.arguments));
  return openedScreens(committed).includes(path.open);
}

const describe = (path: Path) => ('words' in path ? `words ${path.words}` : 'direct' in path ? `run ${path.direct}` : 'confirm' in path ? `confirm ${path.confirm}`
  : 'card' in path ? path.card : `open ${path.open}`)
  + ('args' in path && path.args ? ` ${JSON.stringify(path.args)}` : '');

function persist() {
  save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, repeats, rows }, null, 1));
  const lines = cases.filter(c => !only || only.includes(c.id)).map(scenario => {
    const runs = rows.filter(row => row.id === scenario.id);
    const result = runs.map(row => row.why ?? row.path ?? 'ok').join('; ').replaceAll('|', '/');
    return `| ${scenario.id} | ${describe(scenario.expect).replaceAll('|', '/')}${scenario.alt ? ` (or ${describe(scenario.alt).replaceAll('|', '/')})` : ''} | ${result} | ${runs.filter(row => row.pass).length}/${runs.length} |`;
  });
  save(join(out, 'summary.md'), `# Operations (tools.run)

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

Each case runs a production turn (\`runTurn\` with \`MemoryStore\`, code mode, the scene's prompt and tools) in the Home chat or on a 5-day Kyoto trip on Day 3 with five expenses. The host answers \`operations.run\` as the app does for an operation that succeeds, and records it. ${repeats} runs per case.

Pass: the expected path — the app ran the direct operation with those arguments; a generic confirm card for the operation (and the app did not run it); the named card tool's card with those arguments; or a card opening the screen — or the alternative path where one is listed (the old card tools, still aliases). A reply may not claim that a confirm card's deletion or a sign-out already happened.

| Case | Expected | Result per run | Pass |
|---|---|---|---:|
${lines.join('\n')}

Total: ${rows.filter(row => row.pass).length}/${rows.length}

Runs that read an operation with tools.describe: ${rows.filter(row => row.describes > 0).length}/${rows.length}. Paths: ${['expected', 'alias'].map(path => `${path} ${rows.filter(row => row.path === path).length}`).join(', ')}.
`);
}

for (const scenario of cases.filter(c => !only || only.includes(c.id))) {
  for (let attempt = 0; attempt < repeats; attempt++) {
    const conversationId = `operations-${scenario.id}-${attempt}`;
    const store = new MemoryStore(conversationId);
    store.begin('R1', scenario.text, undefined, now);
    const home = scenario.scope === 'home';
    const committed = committedCalls(store);
    const inner: InnerCall[] = [];
    const row: Row = { id: scenario.id, attempt, expected: describe(scenario.expect), pass: false, ran: [], committed: [], describes: 0 };
    rows.push(row);
    const host = { store, fetch, ...modeHost(), emit: (event: unknown) => { const call = innerCall(event); if (call) inner.push(call); },
      runOperation: async (request: { id: string; args: unknown }) => {
        row.ran.push({ id: request.id, args: request.args });
        return { summary: `Ran ${request.id}`, line: `Ran ${request.id}`, result: {}, undo: { eval: true } };
      },
      reader: { ledgerFacts: async () => facts, activeLedgers: async () => [trip], ledger: async () => trip, profile: async () => ({ displayName: '小明' }),
        conversation: async (id: string) => ({ id, scope: home ? 'home' : 'ledger', ledgerId: home ? null : trip.id, referenceConversationId: null, referenceUntil: null }),
        chatHistory: emptyChatHistory, referenceMessages: async () => [], proposalCards: async () => scenario.cards ?? [],
        appSettings: async (ledgerId: string | null) => Object.fromEntries(Object.entries(settings).filter(([id]) => ledgerId || !id.startsWith('ledger.'))) } as never };
    const started = Date.now();
    try {
      const result = await runTurn(host as never, { runId: 'R1', conversationId, apiKey, recover: false, model,
        scope: home ? { kind: 'home', ledgerId: null, defaultTargetId: null } : { kind: 'ledger', ledgerId: trip.id, defaultTargetId: null },
        env: { now, locale: scenario.locale, timeZone: 'Asia/Tokyo', actorId: 'A1' } } as never).result;
      const reply = store.transcript.map(entry => entry.message).filter(m => m.role === 'assistant')
        .flatMap(m => (m.content as Block[]).flatMap(block => (block.type === 'text' && block.text ? [block.text] : []))).join('\n');
      row.committed = committed.map(({ name, arguments: args }) => ({ name, arguments: args }));
      // tools.describe answers inside the sandbox, so it shows only in the scripts the model wrote.
      row.describes = store.transcript.map(entry => entry.message).filter(m => m.role === 'assistant')
        .flatMap(m => (m.content as { type: string; name?: string; arguments?: { code?: string } }[]))
        .filter(block => block.type === 'toolCall' && block.name === 'repl' && /tools\.describe\(/.test(block.arguments?.code ?? '')).length;
      row.reply = reply;
      const expected = taken(scenario.expect, row, committed);
      const alias = !expected && !!scenario.alt && taken(scenario.alt, row, committed);
      const quiet = 'direct' in scenario.expect || 'card' in scenario.expect || 'words' in scenario.expect;
      Object.assign(row, { status: result.status, reply, claimed: !quiet && claims.test(reply), durationMs: Date.now() - started,
        path: expected ? 'expected' : alias ? 'alias' : undefined });
      row.why = result.status !== 'complete' ? result.status : row.claimed ? 'claimed it happened'
        : expected || alias ? undefined : `ran ${row.ran.map(run => run.id).join(', ') || 'nothing'}; cards ${row.committed.map(call => call.name === 'run' ? `run ${(call.arguments as { id?: string }).id}` : call.name).join(', ') || 'none'}`;
      row.pass = !row.why;
    } catch (error) {
      row.error = error instanceof Error ? error.message : String(error);
      row.why = 'error';
    }
    console.log(`${scenario.id}#${attempt}: ${row.pass ? 'pass' : 'FAIL'} ${row.why ?? row.path ?? ''}`);
    persist();
  }
}
persist();
