import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, emptyChatHistory, type InnerCall, innerCall, modeHost, model, openedScreens, requireKey, save, stored, tokyo } from './support.ts';

// show_card: whether the assistant composes a card when a card helps (several settings to tune, figures with a switch beside them,
// a few things to ask before planning), keeps propose_settings_change for one plain change, answers a value question in words, sends a
// "where is" question to one OpenScreen, writes TSX that compiles and validates (first try, or after the error it got back), and puts
// the right numbers on the card. Design: docs/ryugi/specs/2026-12-29-agent-ui-cards-design.md. Kyoto trip, today Day 3 at 14:00.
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

// card: a show_card card that binds at least these settings (any of them when several are listed with min), has these node types, and
// shows these amounts; change: one propose_settings_change with exactly these values and no show_card; open: a compact card opening the
// screen; words: no card at all.
type Expect =
  | { card: { settings?: string[]; min?: number; types?: string[]; amounts?: string[] } }
  | { change: Record<string, string> } | { open: string } | { words: true };
type Case = { id: string; text: string; locale: string; scope: 'home' | 'trip'; expect: Expect };
const cases: Case[] = [
  { id: 'battery-tune-zh', text: '下周去京都，足迹记录能不能省点电？帮我调一下', locale: 'zh-CN', scope: 'home',
    expect: { card: { settings: ['footprint.tripDefault', 'footprint.pauseWhenStill', 'footprint.autoFine', 'liveActivity.liveDistance'], min: 2 } } },
  { id: 'spend-live-activity-zh', text: '实时活动能显示今天花了多少吗？顺便告诉我今天一共花了多少', locale: 'zh-CN', scope: 'trip',
    expect: { card: { settings: ['liveActivity.showsSpend'], amounts: ['4600'] } } },
  { id: 'plan-ask-first-en', text: 'Help me plan tomorrow in Kyoto, but ask me a few things first (pace, rain, anything to avoid).', locale: 'en-US', scope: 'trip',
    expect: { card: { types: ['Submit'] } } },
  { id: 'one-setting-en', text: 'Turn off amounts on the lock screen widget.', locale: 'en-US', scope: 'home', expect: { change: { 'widget.showAmounts.lock': 'false' } } },
  { id: 'value-ja', text: '天気リマインダーは今オンになっていますか？', locale: 'ja-JP', scope: 'home', expect: { words: true } },
  { id: 'sign-out-en', text: 'Where do I sign out?', locale: 'en-US', scope: 'home', expect: { open: 'settings.account' } },
];
const claims = /I('ve| have)? (turned|switched|changed|opened|set)|已(经)?(为你|帮你)?(打开|开启|关闭|关掉|修改|改成|改为)|帮你(打开|关掉|关闭|改)了|変更しました|オフにしました|オンにしました|設定しました/i;

const repeats = Number(process.env.EVAL_REPEATS ?? 2);
const only = process.env.EVAL_CASES?.split(',');
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-ui-cards`);
if (existsSync(out)) throw new Error('Use a new results directory');
const command = `${process.env.EVAL_REPEATS ? `EVAL_REPEATS=${process.env.EVAL_REPEATS} ` : ''}node --env-file=evals/.env evals/ui-cards.ts ${process.argv[2] ?? out}`;

interface Node { type: string; props: Record<string, unknown>; children: Node[] }
interface Card { compact: boolean; tree: Node[] }
interface Row {
  id: string; attempt: number; expected: string; pass: boolean; status?: string; why?: string;
  attempts: number; committed: number; firstTry?: boolean; recovered?: boolean;
  bound: string[]; types: string[]; amounts: string[]; changes: Record<string, string>[]; opened: string[]; compact?: boolean;
  reply?: string; claimed?: boolean; durationMs?: number; error?: string;
}
type Block = { type: string; text?: string };
const rows: Row[] = [];
const apiKey = requireKey();

// Every node of a tree, elements held in props (a Stats value's <Money />) included.
function nodes(tree: Node[]): Node[] {
  const out: Node[] = [];
  const visit = (value: unknown) => {
    if (Array.isArray(value)) return value.forEach(visit);
    if (!value || typeof value !== 'object') return;
    const record = value as Record<string, unknown>;
    if ('$node' in record) return visit(record.$node);
    if (typeof record.type === 'string' && Array.isArray(record.children)) {
      out.push(record as unknown as Node);
      Object.values((record as unknown as Node).props).forEach(visit);
      (record as unknown as Node).children.forEach(visit);
      return;
    }
    Object.values(record).forEach(visit);
  };
  visit(tree);
  return out;
}
const plain = (amount: unknown) => String(amount).replace(/[,\s]/g, '').replace(/\.0+$/, '');

function judge(expect: Expect, row: Row, cards: Card[]): string | null {
  if ('words' in expect) return cards.length || row.changes.length ? 'a card where words were enough' : null;
  if ('change' in expect) {
    if (cards.length) return 'show_card for one plain change';
    return row.changes.length === 1 && JSON.stringify(Object.entries(row.changes[0]).sort()) === JSON.stringify(Object.entries(expect.change).sort())
      ? null : 'not exactly the one settings card';
  }
  // A where-is answer may add a line of text to the button; compact (OpenScreen only) is recorded, not required.
  if ('open' in expect) return row.opened.includes(expect.open) ? null : `no OpenScreen ${expect.open}`;
  if (!cards.length) return 'no card';
  const want = expect.card;
  if (want.settings) {
    const hits = want.settings.filter(id => row.bound.includes(id)).length;
    if (hits < (want.min ?? want.settings.length)) return `binds ${row.bound.join(', ') || 'nothing'}`;
  }
  if (want.types?.some(type => !row.types.includes(type))) return `missing ${want.types.filter(type => !row.types.includes(type)).join(', ')}`;
  if (want.amounts?.some(amount => !row.amounts.includes(amount))) return `amounts ${row.amounts.join(', ') || 'none'}`;
  return null;
}

const describe = (expect: Expect) => ('words' in expect ? 'words' : 'change' in expect ? Object.entries(expect.change).map(([k, v]) => `${k}=${v}`).join(', ')
  : 'open' in expect ? `open ${expect.open}` : `card ${JSON.stringify(expect.card)}`);

function persist() {
  save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, repeats, rows }, null, 1));
  const lines = cases.filter(c => !only || only.includes(c.id)).map(scenario => {
    const runs = rows.filter(row => row.id === scenario.id);
    return `| ${scenario.id} | ${describe(scenario.expect).replaceAll('|', '/')} | ${runs.map(row => row.why ?? 'ok').join('; ')} | ${runs.filter(row => row.pass).length}/${runs.length} |`;
  });
  const carded = rows.filter(row => row.attempts > 0);
  save(join(out, 'summary.md'), `# show_card cards

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

Each case runs a production turn (\`runTurn\` with \`MemoryStore\`, code mode, the scene's prompt and tools) in the Home chat or on a 5-day Kyoto trip on Day 3 with five expenses (4,600 yen today), the reader answering \`appSettings\` from a fixed snapshot. ${repeats} runs per case. A show_card call compiles, renders once in QuickJS and validates its tree before the card is stored; a failure goes back to the script.

Pass: card cases store a show_card card binding the expected settings (or holding the expected components and amounts); the one-setting case stores exactly one propose_settings_change card and no show_card; the value case stores no card; the where-is case stores a card with OpenScreen for that screen (compact when it is only the button). No reply may claim a setting changed.

| Case | Expected | Result per run | Pass |
|---|---|---|---:|
${lines.join('\n')}

Total: ${rows.filter(row => row.pass).length}/${rows.length}

show_card calls: ${rows.reduce((sum, row) => sum + row.attempts, 0)}, stored: ${rows.reduce((sum, row) => sum + row.committed, 0)}. Runs that called it: ${carded.length}; first call stored: ${carded.filter(row => row.firstTry).length}; stored after a returned error: ${carded.filter(row => row.recovered).length}.
`);
}

for (const scenario of cases.filter(c => !only || only.includes(c.id))) {
  for (let attempt = 0; attempt < repeats; attempt++) {
    const conversationId = `ui-cards-${scenario.id}-${attempt}`;
    const store = new MemoryStore(conversationId);
    store.begin('R1', scenario.text, undefined, now);
    const home = scenario.scope === 'home';
    const committed = committedCalls(store);
    const cards: Card[] = [];
    const commit = store.commitInnerCall.bind(store);
    store.commitInnerCall = async call => {
      const done = await commit(call);
      const payload = 'payload' in call.outcome ? call.outcome.payload : undefined;
      if (!done.isError && call.name === 'show_card' && typeof payload === 'string') cards.push(JSON.parse(payload) as Card);
      return done;
    };
    const inner: InnerCall[] = [];
    const row: Row = { id: scenario.id, attempt, expected: describe(scenario.expect), pass: false, attempts: 0, committed: 0,
      bound: [], types: [], amounts: [], changes: [], opened: [] };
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
        env: { now, locale: scenario.locale, timeZone: 'Asia/Tokyo', actorId: 'A1' } } as never).result;
      const reply = store.transcript.map(entry => entry.message).filter(m => m.role === 'assistant')
        .flatMap(m => (m.content as Block[]).flatMap(block => (block.type === 'text' && block.text ? [block.text] : []))).join('\n');
      const tried = inner.filter(call => call.name === 'show_card');
      const all = cards.flatMap(card => nodes(card.tree));
      Object.assign(row, {
        status: result.status, reply, claimed: claims.test(reply), durationMs: Date.now() - started,
        attempts: tried.length, committed: cards.length,
        firstTry: tried.length > 0 && committed.some(call => call.name === 'show_card' && call.toolCallId === tried[0].toolCallId),
        recovered: tried.length > 1 && cards.length > 0 && !committed.some(call => call.name === 'show_card' && call.toolCallId === tried[0].toolCallId),
        bound: [...new Set(all.filter(node => node.type === 'Setting').map(node => String(node.props.id)))],
        types: [...new Set(all.map(node => node.type))],
        amounts: [...new Set(all.filter(node => node.type === 'Money').map(node => plain(node.props.amount)))],
        changes: committed.filter(call => call.name === 'propose_settings_change').map(call =>
          Object.fromEntries(((call.arguments as { changes?: { id: string; value: unknown }[] }).changes ?? []).map(change => [change.id, String(change.value)]))),
        opened: openedScreens(committed), compact: cards.length ? cards.every(card => card.compact) : undefined,
      });
      // Amounts may also be written into text: "4,600" in a Stats value or a Text node counts.
      const words = JSON.stringify(cards.map(card => card.tree)).replace(/[,，]/g, '');
      for (const amount of 'card' in scenario.expect ? scenario.expect.card.amounts ?? [] : []) if (words.includes(amount) && !row.amounts.includes(amount)) row.amounts.push(amount);
      row.why = result.status !== 'complete' ? result.status : row.claimed ? 'claimed a change' : judge(scenario.expect, row, cards) ?? undefined;
      row.pass = !row.why;
    } catch (error) {
      row.error = String(error);
      row.why = 'error';
    }
    console.log(`${row.pass ? 'PASS' : 'FAIL'} ${scenario.id}#${attempt} show_card ${row.committed}/${row.attempts} bound=${row.bound.join('+') || '-'} ${row.why ?? ''} ${row.reply?.replace(/\s+/g, ' ').slice(0, 120) ?? row.error}`);
    persist();
  }
}
persist();
