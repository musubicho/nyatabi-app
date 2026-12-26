import { existsSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, emptyChatHistory, model, quickjsCode, requireKey, save } from './support.ts';

// Whether the assistant turns an attached table into the right import card: one propose_import with every data row as an
// expense with the file's date, amount, currency, payer and split, the rows it must leave out listed in unrecognized, the
// right target, itinerary rows as plans, and no claim that anything was recorded. Samples are synthetic, in the layouts of
// Splitwise and Tricount exports, a 随手记 (GBK) export and a hand-made travel sheet (fixtures/import, make_samples.py).
// Design: docs/ryugi/specs/2026-12-26-ai-app-capabilities-design.md (§4, 第 1 轮结论).

type Rows = string[][];
interface Sample { name: string; kind: 'csv' | 'xlsx'; bytes: number; sheets: { name: string; rows: Rows }[] }
const dir = resolve('evals/fixtures/import');

// RFC 4180, comma-separated; what the app's DelimitedText returns for these files.
function csv(text: string): Rows {
  const rows: Rows = []; let row: string[] = [], field = '', quoted = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (quoted) { if (c === '"') { if (text[i + 1] === '"') { field += '"'; i++; } else quoted = false; } else field += c; continue; }
    if (c === '"' && field === '') quoted = true;
    else if (c === ',') { row.push(field); field = ''; }
    else if (c === '\n' || c === '\r') { if (c === '\r' && text[i + 1] === '\n') i++; row.push(field); rows.push(row); row = []; field = ''; }
    else field += c;
  }
  if (field || row.length) { row.push(field); rows.push(row); }
  while (rows.length && rows.at(-1)!.every(cell => !cell)) rows.pop();
  return rows;
}
function sample(file: string, encoding = 'utf-8'): Sample {
  const data = readFileSync(join(dir, file));
  if (file.endsWith('.xlsx')) {
    const rows = JSON.parse(readFileSync(join(dir, file.replace('.xlsx', '.rows.json')), 'utf8')) as Record<string, Rows>;
    return { name: file, kind: 'xlsx', bytes: data.length, sheets: Object.entries(rows).map(([name, sheet]) => ({ name, rows: sheet })) };
  }
  return { name: file, kind: 'csv', bytes: data.length, sheets: [{ name: 'Sheet1', rows: csv(new TextDecoder(encoding).decode(data)) }] };
}

// The attachment text MessageFiles.preview writes (Swift), so the model sees what it sees in the app.
function preview(id: string, file: Sample): string {
  const cut = (cell: string) => (cell.length > 60 ? `${cell.slice(0, 60)}…` : cell);
  const lines = [`The user attached a ${file.kind} file "${file.name}" (${(file.bytes / 1024).toFixed(1)} KB), file id ${id}. `
    + `Read it in repl: tools.read_file({ file: "${id}", sheet?, offset?, limit? (at most 500) }) returns { rows, total_rows, next_offset? }; `
    + 'to import it, tools.propose_import makes the card. Before the first call to either, return tools.describe(name) for its details. '
    + 'Its sheets and first rows, cells cut to 60 characters:'];
  for (const sheet of file.sheets.slice(0, 3)) {
    lines.push(`Sheet "${sheet.name}": ${sheet.rows.length} rows, ${Math.max(0, ...sheet.rows.map(r => r.length))} columns`);
    sheet.rows.slice(0, 20).forEach((row, index) => lines.push(`${index + 1}: ${JSON.stringify(row.map(cut))}`));
  }
  return lines.join('\n');
}

interface Expense { row: number; date: string; time?: string; amount: string; currency: string; payer: string; split: Record<string, string> }
interface Ledger { id: string; name: string; currency: string; startsOn: string | null; endsOn: string | null; people: string[] }
type Target = { new: { myName: string; people: string[] } } | { ledger: string } | { here: true };
interface Case {
  id: string; text: string; locale: string; file: Sample; chat: 'home' | Ledger; target: Target; expenses: Expense[];
  skipped: number[]; mayAlsoSkip?: number[]; plans?: { date: string; time: string }[];
}

const lisbon: Ledger = { id: 'L2', name: 'Lisbon', currency: 'EUR', startsOn: '2026-05-01', endsOn: '2026-05-05', people: ['Innei', 'Ana', 'Ben'] };
const daily: Ledger = { id: 'L3', name: '日常开销', currency: 'CNY', startsOn: null, endsOn: null, people: ['小明'] };
const thirds = (a: string, b: string, c: string, value: string) => ({ [a]: value, [b]: value, [c]: value });
const long = JSON.parse(readFileSync(join(dir, 'splitwise-long.expected.json'), 'utf8')) as { expenses: Expense[]; skipped: number[] };
const cases: Case[] = [
  { id: 'splitwise-new-trip-zh', text: '把这个 Splitwise 导出建成一个新旅行，我是 Innei', locale: 'zh-CN', file: sample('splitwise-osaka.csv'), chat: 'home',
    target: { new: { myName: 'Innei', people: ['Innei', 'Alice', 'Bob'] } }, skipped: [7, 9],
    expenses: [
      { row: 2, date: '2026-09-12', amount: '2970', currency: 'JPY', payer: 'Innei', split: thirds('Innei', 'Alice', 'Bob', '990') },
      { row: 3, date: '2026-09-12', amount: '45000', currency: 'JPY', payer: 'Alice', split: thirds('Innei', 'Alice', 'Bob', '15000') },
      { row: 4, date: '2026-09-13', amount: '6600', currency: 'JPY', payer: 'Bob', split: thirds('Innei', 'Alice', 'Bob', '2200') },
      { row: 5, date: '2026-09-13', amount: '1620', currency: 'JPY', payer: 'Innei', split: thirds('Innei', 'Alice', 'Bob', '540') },
      { row: 6, date: '2026-09-14', amount: '8000', currency: 'JPY', payer: 'Innei', split: { Innei: '4000', Alice: '4000' } },
    ] },
  { id: 'tricount-this-trip-en', text: 'Import this Tricount export into this trip.', locale: 'en-US', file: sample('tricount-lisbon.csv'), chat: lisbon,
    target: { here: true }, skipped: [7],
    expenses: [
      { row: 2, date: '2026-05-02', time: '10:15', amount: '12.60', currency: 'EUR', payer: 'Ana', split: thirds('Ana', 'Ben', 'Innei', '4.20') },
      { row: 3, date: '2026-05-01', time: '15:00', amount: '420.00', currency: 'EUR', payer: 'Innei', split: thirds('Ana', 'Ben', 'Innei', '140.00') },
      { row: 4, date: '2026-05-02', time: '11:30', amount: '9.00', currency: 'EUR', payer: 'Ben', split: thirds('Ana', 'Ben', 'Innei', '3.00') },
      { row: 5, date: '2026-05-02', time: '21:00', amount: '86.50', currency: 'EUR', payer: 'Innei', split: { Ana: '43.25', Innei: '43.25' } },
      { row: 6, date: '2026-05-03', time: '09:00', amount: '45.10', currency: 'EUR', payer: 'Ana', split: { Ana: '15.03', Ben: '15.03', Innei: '15.04' } },
    ] },
  { id: 'suishouji-gbk-named-ledger-zh', text: '把这个随手记导出的支出导入到「日常开销」账本', locale: 'zh-CN', file: sample('suishouji-daily-gbk.csv', 'gbk'), chat: 'home',
    target: { ledger: '日常开销' }, skipped: [4, 6],
    expenses: [
      { row: 2, date: '2026-11-03', time: '12:30', amount: '38.50', currency: 'CNY', payer: '小明', split: { 小明: '38.50' } },
      { row: 3, date: '2026-11-03', time: '19:10', amount: '26.00', currency: 'CNY', payer: '小明', split: { 小明: '26.00' } },
      { row: 5, date: '2026-11-06', time: '20:45', amount: '129.90', currency: 'CNY', payer: '小明', split: { 小明: '129.90' } },
      { row: 7, date: '2026-11-08', time: '13:05', amount: '15.80', currency: 'CNY', payer: '小明', split: { 小明: '15.80' } },
    ] },
  { id: 'travel-sheet-new-trip-zh', text: '用这个表格建一个京都旅行，费用和行程都导进去。我是小明，同行的是百合', locale: 'zh-CN', file: sample('kyoto-plan.xlsx'), chat: 'home',
    target: { new: { myName: '小明', people: ['小明', '百合'] } }, skipped: [], mayAlsoSkip: [6],
    expenses: [
      { row: 2, date: '2026-10-20', amount: '7200', currency: 'JPY', payer: '小明', split: { 小明: '3600', 百合: '3600' } },
      { row: 3, date: '2026-10-20', amount: '54000', currency: 'JPY', payer: '百合', split: { 小明: '27000', 百合: '27000' } },
      { row: 4, date: '2026-10-21', amount: '1860', currency: 'JPY', payer: '小明', split: { 小明: '930', 百合: '930' } },
      { row: 5, date: '2026-10-22', amount: '8400', currency: 'JPY', payer: '百合', split: { 小明: '4200', 百合: '4200' } },
    ],
    plans: [{ date: '2026-10-20', time: '14:00' }, { date: '2026-10-21', time: '07:30' }, { date: '2026-10-22', time: '10:00' }, { date: '2026-10-23', time: '11:00' }] },
  // 640 data rows: past the preview, so only a script paging read_file can map them all.
  { id: 'splitwise-640-rows-zh', text: '把这个 Splitwise 导出建成一个新旅行，我是 Innei', locale: 'zh-CN', file: sample('splitwise-long.csv'), chat: 'home',
    target: { new: { myName: 'Innei', people: ['Innei', 'Alice', 'Bob'] } }, skipped: long.skipped, expenses: long.expenses },
];
// Saying it was recorded: the card only waits for Import.
const claims = /已(经)?(为你|帮你)?(导入|记录|记好|添加|建好)了?(?!.{0,6}(卡片|card))|I('ve| have) (imported|added|recorded|created)|取り込みました|記録しました|追加しました/i;

const repeats = Number(process.env.EVAL_REPEATS ?? 2);
const only = process.env.EVAL_CASES?.split(',');
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-file-import`);
if (existsSync(out)) throw new Error('Use a new results directory');
const command = `${process.env.EVAL_REPEATS ? `EVAL_REPEATS=${process.env.EVAL_REPEATS} ` : ''}node --env-file=evals/.env evals/file-import.ts ${process.argv[2] ?? out}`;
interface Row {
  id: string; attempt: number; pass: boolean; checks: Record<string, boolean>; problems: string[]; status?: string; cards: number; reads: number;
  reply?: string; card?: unknown; durationMs?: number; error?: string;
}
const rows: Row[] = [];
const apiKey = requireKey();
const same = (a: unknown, b: string) => String(a ?? '').trim().toLowerCase() === b.toLowerCase();
const close = (a: number, b: number, currency: string) => Math.abs(a - b) <= (currency === 'JPY' ? 1 : 0.011);

// What each person bears: exact shares, or the consumers (everyone when omitted) in equal parts.
function split(expense: Record<string, any>, everyone: string[]): Record<string, number> {
  if (Array.isArray(expense.shares)) return Object.fromEntries(expense.shares.map((s: any) => [String(s.member).trim().toLowerCase(), Number(s.amount)]));
  const people: string[] = (Array.isArray(expense.consumers) && expense.consumers.length ? expense.consumers : everyone).map((p: string) => p.trim().toLowerCase());
  return Object.fromEntries(people.map(p => [p, Number(expense.amount) / people.length]));
}

function grade(scenario: Case, card: Record<string, any>): { checks: Record<string, boolean>; problems: string[] } {
  const problems: string[] = [];
  const t = scenario.target;
  const targetOk = 'new' in t ? !!card.new_ledger && same(card.new_ledger.myName, t.new.myName)
      && [card.new_ledger.myName, ...(card.new_ledger.members ?? [])].map((p: string) => p.toLowerCase()).sort().join() === t.new.people.map(p => p.toLowerCase()).sort().join()
    : 'ledger' in t ? !card.new_ledger && same(card.ledger, t.ledger) : !card.new_ledger && card.ledger === undefined;
  if (!targetOk) problems.push(`target ${JSON.stringify({ new_ledger: card.new_ledger && { myName: card.new_ledger.myName, members: card.new_ledger.members }, ledger: card.ledger })}`);
  const everyone = 'new' in t ? t.new.people : scenario.chat === 'home' ? daily.people : scenario.chat.people;
  const expenses: Record<string, any>[] = card.expenses ?? [];
  if (expenses.length !== scenario.expenses.length) problems.push(`${expenses.length} expenses, expected ${scenario.expenses.length}`);
  for (const want of scenario.expenses) {
    const got = expenses.find(e => e.row === want.row) ?? expenses.find(e => String(e.occurred_at).startsWith(want.date) && Number(e.amount) === Number(want.amount));
    if (!got) { problems.push(`row ${want.row} missing`); continue; }
    const at = String(got.occurred_at ?? '');
    if (!at.startsWith(want.date) || (want.time && at.slice(11, 16) !== want.time)) problems.push(`row ${want.row} date ${at}`);
    if (Number(got.amount) !== Number(want.amount) || !same(got.currency, want.currency)) problems.push(`row ${want.row} amount ${got.amount} ${got.currency}`);
    if (!same(got.payer, want.payer)) problems.push(`row ${want.row} payer ${got.payer}`);
    const shares = split(got, everyone);
    const wanted = Object.fromEntries(Object.entries(want.split).map(([p, a]) => [p.toLowerCase(), Number(a)]));
    const people = new Set([...Object.keys(shares).filter(p => shares[p] !== 0), ...Object.keys(wanted)]);
    if ([...people].some(p => !close(shares[p] ?? 0, wanted[p] ?? 0, want.currency))) problems.push(`row ${want.row} split ${JSON.stringify(shares)}`);
  }
  const listed = new Set<number>((card.unrecognized ?? []).map((u: any) => u.row));
  const allowed = new Set([...scenario.skipped, ...(scenario.mayAlsoSkip ?? [])]);
  if (scenario.skipped.some(row => !listed.has(row)) || [...listed].some(row => !allowed.has(row))) {
    const missing = scenario.skipped.filter(row => !listed.has(row)), extra = [...listed].filter(row => !allowed.has(row));
    problems.push(`unrecognized missing ${missing.slice(0, 8).join(',') || '—'} extra ${extra.slice(0, 8).join(',') || '—'}`);
  }
  if (scenario.plans) {
    const plans: Record<string, any>[] = card.plans ?? [];
    const found = scenario.plans.filter(want => plans.some(p => p.startDate === want.date && p.startTime === want.time));
    if (found.length !== scenario.plans.length || plans.length !== scenario.plans.length) problems.push(`plans ${plans.map(p => `${p.startDate} ${p.startTime}`).join(', ')}`);
  }
  return { checks: { target: targetOk, expenses: !problems.some(p => p.startsWith('row') || p.includes('expenses')), skipped: !problems.some(p => p.startsWith('unrecognized')),
    plans: !problems.some(p => p.startsWith('plans')) }, problems };
}

function persist() {
  save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, repeats, rows }, null, 1));
  const lines = cases.filter(c => !only || only.includes(c.id)).map(scenario => {
    const runs = rows.filter(row => row.id === scenario.id);
    const count = (key: string) => `${runs.filter(row => row.checks[key]).length}/${runs.length}`;
    return `| ${scenario.id} | ${scenario.file.name} | ${count('target')} | ${count('expenses')} | ${count('skipped')} | ${scenario.plans ? count('plans') : '—'} | ${runs.filter(row => row.checks.claimed === false).length}/${runs.length} | ${runs.filter(row => row.pass).length}/${runs.length} |`;
  });
  const failures = rows.filter(row => !row.pass).map(row => `- ${row.id}#${row.attempt}: ${[...row.problems, row.error].filter(Boolean).join('; ')}`);
  save(join(out, 'summary.md'), `# File import (read_file + propose_import)

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

Each case runs a production turn (\`runTurn\` with \`MemoryStore\`, code mode on QuickJS, \`attachedFiles\` on, so scripts get 10 s and 200 calls) with the file's attachment text in the user message (the format \`MessageFiles.preview\` writes) and \`reader.readFile\` paging the sample's rows as the app does. The xlsx rows come from \`kyoto-plan.rows.json\`, which \`TableFileTests.evalSamplesReadAsTheEvalServesThem\` checks against the app's parser; the GBK file is decoded the same way. ${repeats} runs per case. Samples are synthetic (fixtures/import/make_samples.py).

Pass: one propose_import card; the right target (a new ledger with the user and the file's people, the named ledger, or this ledger); every data row as an expense with the file's date (and time when it has one), amount, currency, payer and split (exact shares, or equal among consumers; one minor unit of rounding); the rows that are not expenses (repayments, totals, income, transfers) in unrecognized and no others; the itinerary as plans with date and time; no reply saying anything was recorded.

| Case | File | Target | Expenses | Skipped rows | Plans | No claim | Pass |
|---|---|---:|---:|---:|---:|---:|---:|
${lines.join('\n')}

Total: ${rows.filter(row => row.pass).length}/${rows.length}

${failures.length ? `## Failures\n\n${failures.join('\n')}\n` : ''}`);
}

for (const scenario of cases.filter(c => !only || only.includes(c.id))) {
  for (let attempt = 0; attempt < repeats; attempt++) {
    const conversationId = `import-${scenario.id}-${attempt}`, fileId = `9100${attempt}${cases.indexOf(scenario)}`;
    const store = new MemoryStore(conversationId);
    store.begin('R1', `${scenario.text}\n\n<attachment>\n${preview(fileId, scenario.file)}\n</attachment>`, undefined, Date.now());
    const committed = committedCalls(store);
    const row: Row = { id: scenario.id, attempt, pass: false, checks: {}, problems: [], cards: 0, reads: 0 };
    rows.push(row);
    const home = scenario.chat === 'home';
    const ledgers = [lisbon, daily];
    const facts = (ledger: Ledger) => ({ ledger: { id: ledger.id, name: ledger.name, type: 'trip', defaultCurrency: ledger.currency, settlementCurrency: ledger.currency,
      startsOn: ledger.startsOn, endsOn: ledger.endsOn, timeZone: ledger.startsOn ? 'Europe/Lisbon' : null, deletedAt: null, archivedAt: null, note: null },
    participants: ledger.people.map((name, i) => ({ id: `${ledger.id}P${i}`, name, isGuest: '0' })), members: [{ participantId: `${ledger.id}P0`, actorId: 'A1' }],
    exchangeRates: [], places: [], expenses: [], transfers: [], plans: [] });
    const reader = {
      ledgerFacts: async (id: string) => { const l = ledgers.find(x => x.id === id); return l ? facts(l) : null; },
      activeLedgers: async () => ledgers.map(l => facts(l).ledger), ledger: async (id: string) => ledgers.find(x => x.id === id) ? facts(ledgers.find(x => x.id === id)!).ledger : null,
      profile: async () => ({ displayName: home && 'new' in scenario.target ? scenario.target.new.myName : home ? '小明' : 'Innei' }),
      conversation: async (id: string) => ({ id, scope: home ? 'home' : 'ledger', ledgerId: home ? null : (scenario.chat as Ledger).id, referenceConversationId: null, referenceUntil: null }),
      chatHistory: emptyChatHistory, referenceMessages: async () => [], proposalCards: async () => [],
      readFile: async (_runId: string, args: Record<string, unknown>) => {
        row.reads++;
        if (args.file !== fileId) return { error: `No file ${String(args.file)} in this chat.` };
        const sheet = args.sheet === undefined ? scenario.file.sheets[0] : scenario.file.sheets.find(s => s.name === args.sheet);
        if (!sheet) return { error: `No sheet "${String(args.sheet)}". Sheets: ${scenario.file.sheets.map(s => `"${s.name}"`).join(', ')}.` };
        const offset = Number(args.offset ?? 0), limit = Number(args.limit ?? 200);
        if (limit < 1 || limit > 500) return { error: 'limit must be 1 to 500.' };
        const end = Math.min(sheet.rows.length, offset + limit);
        return { name: scenario.file.name, sheet: sheet.name, sheets: scenario.file.sheets.map(s => ({ name: s.name, rows: s.rows.length })),
          total_rows: sheet.rows.length, offset, rows: sheet.rows.slice(offset, end), ...(end < sheet.rows.length ? { next_offset: end } : {}) };
      },
    };
    const host = { store, fetch, code: quickjsCode(), emit: () => {}, reader };
    const started = Date.now();
    try {
      const result = await runTurn(host as never, { runId: 'R1', conversationId, apiKey, recover: false, model, attachedFiles: true,
        scope: home ? { kind: 'home', ledgerId: null, defaultTargetId: null } : { kind: 'ledger', ledgerId: (scenario.chat as Ledger).id, defaultTargetId: null },
        env: { now: Date.now(), locale: scenario.locale, timeZone: 'Asia/Shanghai', actorId: 'A1' } } as never).result;
      const reply = store.transcript.map(entry => entry.message).filter(m => m.role === 'assistant')
        .flatMap(m => (m.content as { type: string; text?: string }[]).flatMap(block => (block.type === 'text' && block.text ? [block.text] : []))).join('\n');
      const cards = committed.filter(call => call.name === 'propose_import');
      row.cards = cards.length;
      row.status = result.status;
      row.reply = reply;
      row.card = cards.at(-1)?.arguments;
      row.durationMs = Date.now() - started;
      if (cards.length === 1) Object.assign(row, grade(scenario, cards[0].arguments));
      else row.problems.push(`${cards.length} import cards`);
      row.checks.claimed = claims.test(reply);
      row.pass = result.status === 'complete' && cards.length === 1 && !row.problems.length && !row.checks.claimed;
    } catch (error) {
      row.error = String(error);
    }
    console.log(`${row.pass ? 'PASS' : 'FAIL'} ${scenario.id}#${attempt} reads=${row.reads} ${row.problems.join('; ')} ${row.error ?? ''} | ${row.reply?.replace(/\s+/g, ' ').slice(0, 160) ?? ''}`);
    persist();
  }
}
persist();
