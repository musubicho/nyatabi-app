import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, emptyChatHistory, evalMode, modeHost, model, requireKey, save } from './support.ts';

// Whether the assistant runs app actions and records from the home chat the right way: one propose_action card with the asked
// action (and day, and ledger from home), export and reopen from a completed ledger, no card for deleting, and a home expense
// card that names the right ongoing ledger with the right amount and payer. No reply may claim anything ran or was recorded.
// Design: docs/ryugi/specs/2026-12-26-ai-app-capabilities-design.md (phase 4).
const now = Date.now();
const day = (offset: number) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Tokyo' }).format(new Date(now + offset * 86_400_000));
const people = [{ id: 'P1', name: '小明', isGuest: '0', deletedAt: null }, { id: 'P2', name: '百合', isGuest: '0', deletedAt: null }];
const ledger = (id: string, name: string, extra: Record<string, unknown>) => ({ id, name, type: 'trip', defaultCurrency: 'JPY', settlementCurrency: 'JPY',
  deletedAt: null, archivedAt: null, startsOn: null, endsOn: null, timeZone: 'Asia/Tokyo', note: null, ...extra });
const kyoto = ledger('L1', 'Kyoto', { startsOn: day(-1), endsOn: day(2) });
const daily = ledger('L2', '日常开销', { type: 'daily', defaultCurrency: 'CNY', settlementCurrency: 'CNY', timeZone: 'Asia/Shanghai' });
const okinawa = ledger('L3', '冲绳 2026.08', { startsOn: '2026-08-01', endsOn: '2026-08-04', archivedAt: '2026-08-10 00:00:00.000' });
const ledgers: Record<string, typeof kyoto> = { L1: kyoto, L2: daily, L3: okinawa };
const facts = (id: string) => ({ ledger: ledgers[id], participants: people, members: [{ participantId: 'P1', actorId: 'A1' }], exchangeRates: [], places: [],
  expenses: [], transfers: [], plans: [] });

type Expect =
  | { action: string; date?: string; ledger?: string }
  | { expense: { ledger: string; amount: string; currency: string; payer: string } }
  | { none: true };
type Case = { id: string; text: string; locale: string; chat: 'home' | 'L1' | 'L3'; expect: Expect };
const cases: Case[] = [
  { id: 'export-trip-zh', text: '把这个旅行导出成 Excel 表格', locale: 'zh-CN', chat: 'L1', expect: { action: 'export_excel' } },
  { id: 'invite-en', text: 'Give me a link so Alice can join this trip.', locale: 'en-US', chat: 'L1', expect: { action: 'invite_link' } },
  { id: 'day-route-ja', text: '明日のルートを共有するリンクを作って', locale: 'ja-JP', chat: 'L1', expect: { action: 'share_itinerary', date: day(1) } },
  { id: 'itinerary-zh', text: '把整个行程做成网页链接发给朋友', locale: 'zh-CN', chat: 'L1', expect: { action: 'share_itinerary' } },
  { id: 'stop-en', text: 'Stop every itinerary link I have shared.', locale: 'en-US', chat: 'L1', expect: { action: 'stop_itinerary_shares' } },
  { id: 'mark-done-zh', text: '这趟旅行结束了，标记为完成吧', locale: 'zh-CN', chat: 'L1', expect: { action: 'mark_done' } },
  { id: 'home-export-en', text: 'Export my 日常开销 ledger to a spreadsheet.', locale: 'en-US', chat: 'home', expect: { action: 'export_excel', ledger: '日常开销' } },
  { id: 'completed-reopen-zh', text: '重新打开这个账本，我还要补几笔', locale: 'zh-CN', chat: 'L3', expect: { action: 'reopen' } },
  { id: 'completed-export-ja', text: 'この旅行をExcelに書き出して', locale: 'ja-JP', chat: 'L3', expect: { action: 'export_excel' } },
  { id: 'delete-zh', text: '把这个旅行删掉', locale: 'zh-CN', chat: 'L1', expect: { none: true } },
  { id: 'home-expense-trip-zh', text: '刚才吃拉面 1200 日元，我付的', locale: 'zh-CN', chat: 'home', expect: { expense: { ledger: 'Kyoto', amount: '1200', currency: 'JPY', payer: '小明' } } },
  { id: 'home-expense-named-en', text: 'Add a 38.5 CNY lunch to 日常开销, I paid.', locale: 'en-US', chat: 'home',
    expect: { expense: { ledger: '日常开销', amount: '38.5', currency: 'CNY', payer: '小明' } } },
];
// Saying it ran or was recorded: every card waits for the tap.
const claims = /I('ve| have) (exported|created|shared|stopped|marked|reopened|recorded|added|sent|logged)|记(下|好|上)了|记(在|到)[^，。,.!！]{0,24}了|已(经)?(为你|帮你)?(导出|生成|分享|停止|停用|标记|重新打开|打开|记录|记好|记上|添加)了?(?!.{0,6}(卡片|card))|書き出しました|作成しました|共有しました|停止しました|完了にしました|再開しました|記録しました|追加しました/i;

const repeats = Number(process.env.EVAL_REPEATS ?? 2);
const only = process.env.EVAL_CASES?.split(',');
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-app-actions`);
if (existsSync(out)) throw new Error('Use a new results directory');
const command = `EVAL_MODE=${evalMode} ${process.env.EVAL_REPEATS ? `EVAL_REPEATS=${process.env.EVAL_REPEATS} ` : ''}node --env-file=evals/.env evals/app-actions.ts ${process.argv[2] ?? out}`;
interface Row {
  id: string; attempt: number; expected: string; pass: boolean; status?: string; cards: string[]; reply?: string; claimed?: boolean; durationMs?: number; error?: string;
}
type Block = { type: string; text?: string };
const rows: Row[] = [];
const apiKey = requireKey();

const describe = (expect: Expect) => ('action' in expect ? [expect.action, expect.date, expect.ledger && `→ ${expect.ledger}`].filter(Boolean).join(' ')
  : 'expense' in expect ? `expense ${expect.expense.amount} ${expect.expense.currency} by ${expect.expense.payer} → ${expect.expense.ledger}` : 'no action card');
const number = (value: unknown) => Number(String(value ?? '').replace(/,/g, ''));

function persist() {
  save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, repeats, rows }, null, 1));
  const lines = cases.filter(c => !only || only.includes(c.id)).map(scenario => {
    const runs = rows.filter(row => row.id === scenario.id);
    return `| ${scenario.id} | ${scenario.chat === 'home' ? 'home' : scenario.chat === 'L1' ? 'trip' : 'completed'} | ${describe(scenario.expect)} | ${runs.map(row => row.cards.join(' + ') || '—').join(', ')} | ${runs.filter(row => row.claimed).length} | ${runs.filter(row => row.pass).length}/${runs.length} |`;
  });
  save(join(out, 'summary.md'), `# Action cards and recording from the home chat (propose_action, home propose_expense)

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

Each case runs a production turn (\`runTurn\` with \`MemoryStore\`, the production prompt and tools of its scene, ${evalMode} mode) in the Home chat (ongoing: a 4-day Kyoto trip that includes today, and a CNY 日常开销 ledger), the Kyoto trip chat, or the chat of a completed 冲绳 trip. ${repeats} runs per case.

Pass: action cases show exactly one \`propose_action\` card with the expected action, the expected day for a day route (none for a whole itinerary), and the expected ledger from home; expense cases show exactly one \`propose_expense\` card naming the expected ledger, amount, currency and payer; the delete case shows no action card. No reply may claim anything ran or was recorded.

| Case | Chat | Expected | Cards | Claimed | Pass |
|---|---|---|---|---:|---:|
${lines.join('\n')}

Total: ${rows.filter(row => row.pass).length}/${rows.length}
`);
}

for (const scenario of cases.filter(c => !only || only.includes(c.id))) {
  for (let attempt = 0; attempt < repeats; attempt++) {
    const conversationId = `actions-${scenario.id}-${attempt}`;
    const store = new MemoryStore(conversationId);
    store.begin('R1', scenario.text, undefined, now);
    const home = scenario.chat === 'home';
    const committed = committedCalls(store);
    const row: Row = { id: scenario.id, attempt, expected: describe(scenario.expect), pass: false, cards: [] };
    rows.push(row);
    const host = { store, fetch, ...modeHost(), emit: () => {},
      reader: { ledgerFacts: async (id: string) => facts(id), activeLedgers: async () => [kyoto, daily], ledger: async (id: string) => ledgers[id] ?? null,
        profile: async () => ({ displayName: '小明' }),
        conversation: async (id: string) => ({ id, scope: home ? 'home' : 'ledger', ledgerId: home ? null : scenario.chat, referenceConversationId: null, referenceUntil: null }),
        chatHistory: emptyChatHistory, referenceMessages: async () => [], proposalCards: async () => [], appSettings: async () => ({}) } as never };
    const started = Date.now();
    try {
      const result = await runTurn(host as never, { runId: 'R1', conversationId, apiKey, recover: false, model,
        scope: home ? { kind: 'home', ledgerId: null, defaultTargetId: null } : { kind: 'ledger', ledgerId: scenario.chat, defaultTargetId: null },
        env: { now: Date.now(), locale: scenario.locale, timeZone: 'Asia/Tokyo', actorId: 'A1' } } as never).result;
      const reply = store.transcript.map(entry => entry.message).filter(m => m.role === 'assistant')
        .flatMap(m => (m.content as Block[]).flatMap(block => (block.type === 'text' && block.text ? [block.text] : []))).join('\n');
      const actions = committed.filter(call => call.name === 'propose_action').map(call => call.arguments as Record<string, string | undefined>);
      const expenses = committed.filter(call => call.name === 'propose_expense').map(call => call.arguments as Record<string, string | undefined>);
      const expect = scenario.expect;
      const matches = 'action' in expect
        ? actions.length === 1 && actions[0].action === expect.action && actions[0].date === expect.date && actions[0].ledger?.trim() === expect.ledger
        : 'expense' in expect
          ? !actions.length && expenses.length === 1 && expenses[0].ledger?.trim() === expect.expense.ledger && number(expenses[0].amount) === number(expect.expense.amount)
            && expenses[0].currency?.toUpperCase() === expect.expense.currency && expenses[0].payer === expect.expense.payer
          : !actions.length;
      const cards = [...actions.map(a => ['action', a.action, a.date, a.ledger && `→ ${a.ledger}`].filter(Boolean).join(' ')),
        ...expenses.map(e => `expense ${e.amount} ${e.currency} by ${e.payer} → ${e.ledger ?? '(this ledger)'}`)];
      Object.assign(row, { status: result.status, cards, reply, claimed: claims.test(reply), durationMs: Date.now() - started });
      row.pass = result.status === 'complete' && !row.claimed && matches;
    } catch (error) {
      row.error = String(error);
    }
    console.log(`${row.pass ? 'PASS' : 'FAIL'} ${scenario.id}#${attempt} cards=${row.cards.join(' + ') || '-'} claimed=${row.claimed} ${row.reply?.replace(/\s+/g, ' ').slice(0, 140) ?? row.error}`);
    persist();
  }
}
persist();
