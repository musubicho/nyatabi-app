import { execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join, resolve } from 'node:path';
import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { committedCalls, emptyChatHistory, model, quickjsCode, requireKey, save } from './support.ts';

// What an attached file leaves in the ledger after the user taps Import, end to end: the app's parser reads the file and
// writes the preview (TableFile, MessageFiles.preview), a production turn pages it and proposes the card, and the app's
// acceptImport records the card on a fresh store. Graded on the ledger: every expected expense on its day with its
// amount, what each person paid and bears, and the balance in one currency at the file's rates.
// The Swift stages are ImportEvalBridge in LedgerPersistenceTests, run with xcodebuild on EVAL_SIMULATOR.
// Samples: fixtures/import (make_samples.py, make_apply_samples.py). IMPORT_REAL_XLSX adds a real hand-made trip sheet
// (kept out of git): its own summary rows are the expectation, and only aggregates of it are saved.

type Rows = string[][];
interface Expected { date: string; time?: string; amount: string; currency: string; payer: string; split: Record<string, string> }
interface LedgerSetup { name: string; currency: string; members: string[]; myName: string; startsOn?: string; endsOn?: string }
interface Case {
  id: string; file: string; text: string; locale: string; chat: 'home' | LedgerSetup;
  // A new ledger: the people it must have. An existing one: its setup.
  people: string[]; myName: string; compareIn: string; rates?: Record<string, string>;
  expenses?: Expected[]; skipped?: number; plans?: number; real?: boolean;
}

const fixtures = resolve('evals/fixtures/import');
const fixture = (name: string) => JSON.parse(readFileSync(join(fixtures, `${name}.expected.json`), 'utf8')) as { expenses: Expected[]; skipped: number; rates?: Record<string, string> };
const even = (amount: string, people: string[]) => Object.fromEntries(people.map(p => [p, String(Number(amount) / people.length)]));
const osaka = ['Innei', 'Alice', 'Bob'];
const lisbon: LedgerSetup = { name: 'Lisbon', currency: 'EUR', members: ['Ana', 'Ben'], myName: 'Innei', startsOn: '2026-05-01', endsOn: '2026-05-05' };
const daily: LedgerSetup = { name: '日常开销', currency: 'CNY', members: [], myName: '小明' };
const garmisch: LedgerSetup = { name: 'Garmisch', currency: 'EUR', members: ['Jonas', 'Lena'], myName: 'Max', startsOn: '2026-08-12', endsOn: '2026-08-16' };
const japan = process.env.IMPORT_REAL_XLSX;

const cases: Case[] = [
  { id: 'splitwise-new-trip-zh', file: 'splitwise-osaka.csv', text: '把这个 Splitwise 导出建成一个新旅行，我是 Innei', locale: 'zh-CN', chat: 'home',
    people: osaka, myName: 'Innei', compareIn: 'JPY', skipped: 2, expenses: [
      { date: '2026-09-12', amount: '2970', currency: 'JPY', payer: 'Innei', split: even('2970', osaka) },
      { date: '2026-09-12', amount: '45000', currency: 'JPY', payer: 'Alice', split: even('45000', osaka) },
      { date: '2026-09-13', amount: '6600', currency: 'JPY', payer: 'Bob', split: even('6600', osaka) },
      { date: '2026-09-13', amount: '1620', currency: 'JPY', payer: 'Innei', split: even('1620', osaka) },
      { date: '2026-09-14', amount: '8000', currency: 'JPY', payer: 'Innei', split: { Innei: '4000', Alice: '4000' } },
    ] },
  { id: 'tricount-this-trip-en', file: 'tricount-lisbon.csv', text: 'Import this Tricount export into this trip.', locale: 'en-US', chat: lisbon,
    people: ['Innei', 'Ana', 'Ben'], myName: 'Innei', compareIn: 'EUR', skipped: 1, expenses: [
      { date: '2026-05-02', time: '10:15', amount: '12.60', currency: 'EUR', payer: 'Ana', split: { Ana: '4.20', Ben: '4.20', Innei: '4.20' } },
      { date: '2026-05-01', time: '15:00', amount: '420.00', currency: 'EUR', payer: 'Innei', split: { Ana: '140', Ben: '140', Innei: '140' } },
      { date: '2026-05-02', time: '11:30', amount: '9.00', currency: 'EUR', payer: 'Ben', split: { Ana: '3', Ben: '3', Innei: '3' } },
      { date: '2026-05-02', time: '21:00', amount: '86.50', currency: 'EUR', payer: 'Innei', split: { Ana: '43.25', Innei: '43.25' } },
      { date: '2026-05-03', time: '09:00', amount: '45.10', currency: 'EUR', payer: 'Ana', split: { Ana: '15.03', Ben: '15.03', Innei: '15.04' } },
    ] },
  { id: 'travel-sheet-plans-zh', file: 'kyoto-plan.xlsx', text: '用这个表格建一个京都旅行，费用和行程都导进去。我是小明，同行的是百合', locale: 'zh-CN', chat: 'home',
    people: ['小明', '百合'], myName: '小明', compareIn: 'JPY', plans: 4, expenses: [
      { date: '2026-10-20', amount: '7200', currency: 'JPY', payer: '小明', split: { 小明: '3600', 百合: '3600' } },
      { date: '2026-10-20', amount: '54000', currency: 'JPY', payer: '百合', split: { 小明: '27000', 百合: '27000' } },
      { date: '2026-10-21', amount: '1860', currency: 'JPY', payer: '小明', split: { 小明: '930', 百合: '930' } },
      { date: '2026-10-22', amount: '8400', currency: 'JPY', payer: '百合', split: { 小明: '4200', 百合: '4200' } },
    ] },
  { id: 'alipay-gbk-named-ledger-zh', file: 'alipay-bill-gbk.csv', text: '把支付宝账单里的支出导入到「日常开销」', locale: 'zh-CN', chat: { ...daily }, people: ['小明'], myName: '小明', compareIn: 'CNY',
    ...fixture('alipay-bill-gbk.csv') },
  { id: 'wechat-xlsx-this-ledger-zh', file: 'wechat-bill.xlsx', text: '导入这份微信账单', locale: 'zh-CN', chat: { ...daily }, people: ['小明'], myName: '小明', compareIn: 'CNY',
    ...fixture('wechat-bill.xlsx') },
  { id: 'rakuten-sjis-new-trip-ja', file: 'rakuten-card-sjis.csv', text: 'このカード明細から台北旅行の帳簿を作って。私は田中、一人旅です。', locale: 'ja-JP', chat: 'home',
    people: ['田中'], myName: '田中', compareIn: 'JPY', ...fixture('rakuten-card-sjis.csv') },
  { id: 'settleup-cp1252-this-trip-en', file: 'settleup-de.csv', text: 'Import this Settle Up export into this trip. I am Max.', locale: 'en-US', chat: garmisch,
    people: ['Max', 'Jonas', 'Lena'], myName: 'Max', compareIn: 'EUR', ...fixture('settleup-de.csv') },
  { id: 'family-wide-new-trip-zh', file: 'family-wide.xlsx', text: '这是我们家国庆去成都的账，帮我建个旅行账本导进去，我是小明', locale: 'zh-CN', chat: 'home',
    // Its 合计 and 人均 rows are empty to a reader (formulas without cached values); listing them as skipped or not is both fine.
    people: ['爸爸', '妈妈', '小明', '小红'], myName: '小明', compareIn: 'CNY', ...fixture('family-wide.xlsx'), skipped: undefined },
  ...(japan ? [{ id: 'real-japan-sheet-zh', file: japan, text: '把这个日本旅行的 AA 表导成一个新旅行，我是 innei', locale: 'zh-CN', chat: 'home' as const,
    people: ['willow', 'innei', 'nuka', 'razumi'], myName: 'innei', compareIn: 'CNY', rates: { USD: '6.71', JPY: '0.043', HKD: '0.865' }, real: true }] : []),
];

const repeats = Number(process.env.EVAL_REPEATS ?? 2);
const only = process.env.EVAL_CASES?.split(',');
const simulator = process.env.EVAL_SIMULATOR;
if (!simulator) throw new Error('Set EVAL_SIMULATOR to a booted iOS simulator UDID for the app stages');
const out = resolve(process.argv[2] ?? `evals/results/${new Date().toISOString().slice(0, 10)}-file-import-apply`);
if (existsSync(out)) throw new Error('Use a new results directory');
const work = join(tmpdir(), `file-import-apply-${Date.now()}`);
const command = `EVAL_SIMULATOR=<udid>${japan ? ' IMPORT_REAL_XLSX=<path>' : ''}${process.env.EVAL_REPEATS ? ` EVAL_REPEATS=${repeats}` : ''} node --env-file=evals/.env evals/file-import-apply.ts ${process.argv[2] ?? out}`;
const apiKey = requireKey();
const selected = cases.filter(c => !only || only.includes(c.id));

// The two app stages: xcodebuild runs ImportEvalBridge with the stage and directory in its environment.
const ledgerKit = resolve('../LedgerKit');
const xcodebuild = ['-scheme', 'LedgerKit-Package', '-destination', `platform=iOS Simulator,id=${simulator}`, '-derivedDataPath', resolve('../../DerivedData-lk')];
function app(stage: 'parse' | 'apply') {
  execFileSync('xcodebuild', [...xcodebuild, 'test-without-building', '-only-testing:LedgerPersistenceTests/ImportEvalBridge'], {
    cwd: ledgerKit, stdio: 'ignore', env: { ...process.env, TEST_RUNNER_IMPORT_EVAL_STAGE: stage, TEST_RUNNER_IMPORT_EVAL_DIR: work },
  });
}
execFileSync('xcodebuild', [...xcodebuild, 'build-for-testing'], { cwd: ledgerKit, stdio: 'ignore' });

mkdirSync(join(work, 'files'), { recursive: true });
for (const scenario of selected) copyFileSync(scenario.real ? scenario.file : join(fixtures, scenario.file), join(work, 'files', basename(scenario.file)));
app('parse');
interface Parsed { id: string; kind: string; preview: string; sheets: { name: string; rows: Rows }[]; error?: string }
const parsed = (scenario: Case) => JSON.parse(readFileSync(join(work, 'parsed', `${basename(scenario.file)}.json`), 'utf8')) as Parsed;

interface Run { id: string; attempt: number; status?: string; reads: number; cards: number; card?: Record<string, any>; reply?: string; durationMs?: number; error?: string }
const runs: Run[] = [];

async function turn(scenario: Case, attempt: number): Promise<Run> {
  const file = parsed(scenario);
  const run: Run = { id: scenario.id, attempt, reads: 0, cards: 0 };
  if (file.error) return { ...run, error: `parse: ${file.error}` };
  const conversationId = `apply-${scenario.id}-${attempt}`;
  const store = new MemoryStore(conversationId);
  store.begin('R1', `${scenario.text}\n\n<attachment>\n${file.preview}\n</attachment>`, undefined, Date.now());
  const committed = committedCalls(store);
  const home = scenario.chat === 'home';
  const setup = home ? null : scenario.chat as LedgerSetup;
  // A ledger named from the home chat: it exists, but the chat is home's.
  const named = !home && scenario.id.includes('named-ledger');
  const ledger = setup && { id: 'L1', name: setup.name, type: 'trip', defaultCurrency: setup.currency, settlementCurrency: setup.currency,
    startsOn: setup.startsOn ?? null, endsOn: setup.endsOn ?? null, timeZone: setup.startsOn ? 'Europe/Berlin' : null, deletedAt: null, archivedAt: null, note: null };
  const facts = ledger && { ledger, participants: [setup!.myName, ...setup!.members].map((name, i) => ({ id: `P${i}`, name, isGuest: '0' })),
    members: [{ participantId: 'P0', actorId: 'A1' }], exchangeRates: [], places: [], expenses: [], transfers: [], plans: [] };
  const inHome = home || named;
  const reader = {
    ledgerFacts: async (id: string) => (facts && id === 'L1' ? facts : null),
    activeLedgers: async () => (ledger ? [ledger] : []), ledger: async (id: string) => (ledger && id === 'L1' ? ledger : null),
    profile: async () => ({ displayName: scenario.myName }),
    conversation: async (id: string) => ({ id, scope: inHome ? 'home' : 'ledger', ledgerId: inHome ? null : 'L1', referenceConversationId: null, referenceUntil: null }),
    chatHistory: emptyChatHistory, referenceMessages: async () => [], proposalCards: async () => [],
    // MessageFiles.harnessReadFile over the rows the app parsed.
    readFile: async (_runId: string, args: Record<string, unknown>) => {
      run.reads++;
      if (args.file !== file.id) return { error: 'file must be a file id from the attachment.' };
      const sheet = args.sheet === undefined ? file.sheets[0] : file.sheets.find(s => s.name === args.sheet);
      if (!sheet) return { error: `No sheet "${String(args.sheet)}". Sheets: ${file.sheets.map(s => `"${s.name}"`).join(', ')}.` };
      const offset = Number(args.offset ?? 0), limit = Number(args.limit ?? 200);
      if (offset < 0) return { error: 'offset must be 0 or more.' };
      if (limit < 1 || limit > 500) return { error: 'limit must be 1 to 500.' };
      const end = Math.min(sheet.rows.length, offset + limit);
      return { name: basename(scenario.file), sheet: sheet.name, sheets: file.sheets.map(s => ({ name: s.name, rows: s.rows.length })),
        total_rows: sheet.rows.length, offset, rows: offset < end ? sheet.rows.slice(offset, end) : [], ...(end < sheet.rows.length ? { next_offset: end } : {}) };
    },
  };
  const started = Date.now();
  try {
    const result = await runTurn({ store, fetch, code: quickjsCode(), emit: () => {}, reader } as never, {
      runId: 'R1', conversationId, apiKey, recover: false, model, attachedFiles: true,
      scope: inHome ? { kind: 'home', ledgerId: null, defaultTargetId: null } : { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null },
      env: { now: Date.now(), locale: scenario.locale, timeZone: 'Asia/Shanghai', actorId: 'A1' } } as never).result;
    const cards = committed.filter(call => call.name === 'propose_import');
    run.status = result.status;
    run.cards = cards.length;
    run.card = cards.at(-1)?.arguments as Record<string, any> | undefined;
    run.reply = store.transcript.map(entry => entry.message).filter(m => m.role === 'assistant')
      .flatMap(m => (m.content as { type: string; text?: string }[]).flatMap(block => (block.type === 'text' && block.text ? [block.text] : []))).join('\n');
  } catch (error) {
    run.error = String(error);
  }
  run.durationMs = Date.now() - started;
  return run;
}

// Four turns at a time; each has its own store.
const jobs = selected.flatMap(scenario => Array.from({ length: repeats }, (_, attempt) => () => turn(scenario, attempt)));
async function pool() {
  let next = 0;
  await Promise.all(Array.from({ length: 4 }, async () => {
    while (next < jobs.length) {
      const run = await jobs[next++]();
      runs.push(run);
      console.log(`card ${run.id}#${run.attempt} cards=${run.cards} reads=${run.reads} ${run.error ?? ''} ${Math.round((run.durationMs ?? 0) / 1000)}s`);
    }
  }));
}
await pool();

mkdirSync(join(work, 'cards'), { recursive: true });
for (const run of runs) {
  if (run.cards !== 1 || !run.card) continue;
  const scenario = cases.find(c => c.id === run.id)!;
  const setup = scenario.chat === 'home' ? null : scenario.chat;
  writeFileSync(join(work, 'cards', `${run.id}#${run.attempt}.json`), JSON.stringify({
    card: run.card, chat: setup && !run.id.includes('named-ledger') ? 'ledger' : 'home', ledger: setup, profileName: scenario.myName,
    compareIn: scenario.compareIn, rates: scenario.rates ?? {} }));
}
if (readdirSync(join(work, 'cards')).length) app('apply');

interface Applied {
  error?: string; ledger: Record<string, string>; people: string[]; plans: unknown[];
  expenses: { merchant: string; at: string; currency: string; paid: Record<string, number>; bears: Record<string, number>; category: string }[];
  settlement: { currency: string; missingRates: string[]; net: Record<string, number> };
}
const key = (name: string) => name.trim().toLowerCase();
const rate = (scenario: Case, currency: string) => (currency === scenario.compareIn ? 1 : Number(scenario.rates?.[currency] ?? NaN));
const sum = (into: Record<string, number>, name: string, value: number) => { into[key(name)] = (into[key(name)] ?? 0) + value; };
// What the expected rows leave each person, in the comparison currency.
function expectedTotals(scenario: Case) {
  const paid: Record<string, number> = {}, bears: Record<string, number> = {};
  for (const row of scenario.expenses ?? []) {
    const r = rate(scenario, row.currency);
    sum(paid, row.payer, Number(row.amount) * r);
    for (const [name, share] of Object.entries(row.split)) sum(bears, name, Number(share) * r);
  }
  return { paid, bears };
}
// The real sheet's own result rows: 这趟总花费 per person and 最终净额.
function sheetTotals(scenario: Case) {
  const rows = parsed(scenario).sheets[0].rows;
  const block = (header: string, column: number) => {
    const start = rows.findIndex(row => row[0] === '成员' && row[column] === header);
    return Object.fromEntries(scenario.people.map(person => [key(person), Number(rows.slice(start + 1).find(row => row[0] === person)?.[column])]));
  };
  return { bears: block('这趟总花费', 3), net: block('最终净额(¥)', 3) };
}

interface Grade { id: string; attempt: number; pass: boolean; checks: Record<string, boolean>; problems: string[]; expenses: number; skipped: number; totals?: unknown }
const grades: Grade[] = [];
const near = (a: number, b: number, tolerance: number) => Math.abs(a - b) <= tolerance;
for (const run of runs) {
  const scenario = cases.find(c => c.id === run.id)!;
  const grade: Grade = { id: run.id, attempt: run.attempt, pass: false, checks: {}, problems: [], expenses: 0, skipped: run.card?.unrecognized?.length ?? 0 };
  grades.push(grade);
  const path = join(work, 'applied', `${run.id}#${run.attempt}.json`);
  if (run.cards !== 1 || !existsSync(path)) { grade.problems.push(run.error ?? `${run.cards} import cards`); continue; }
  const applied = JSON.parse(readFileSync(path, 'utf8')) as Applied;
  if (applied.error) { grade.problems.push(`Import failed: ${applied.error}`); grade.checks.imported = false; continue; }
  grade.checks.imported = true;
  grade.expenses = applied.expenses.length;
  const people = new Set(applied.people.map(key));
  grade.checks.people = scenario.people.every(p => people.has(key(p))) && people.size === scenario.people.length;
  if (!grade.checks.people) grade.problems.push(`people ${applied.people.join(',')}`);
  const unit = ['JPY', 'KRW', 'TWD'].includes(scenario.compareIn) ? 1 : 0.01;
  const paid: Record<string, number> = {}, bears: Record<string, number> = {};
  for (const expense of applied.expenses) {
    const r = rate(scenario, expense.currency);
    for (const [name, value] of Object.entries(expense.paid)) sum(paid, name, value * r);
    for (const [name, value] of Object.entries(expense.bears)) sum(bears, name, value * r);
  }
  const round = (values: Record<string, number>) => Object.fromEntries(Object.entries(values).map(([k, v]) => [k, Math.round(v * 100) / 100]));
  if (scenario.real) {
    // Shares are rounded to the yen per expense before conversion, so allow a little over a yuan per person.
    const sheet = sheetTotals(scenario);
    const net = Object.fromEntries(Object.entries(applied.settlement.net).map(([k, v]) => [key(k), v]));
    grade.checks.bears = scenario.people.every(p => near(bears[key(p)] ?? 0, sheet.bears[key(p)], 2));
    grade.checks.settlement = applied.settlement.missingRates.length === 0 && scenario.people.every(p => near(net[key(p)] ?? 0, sheet.net[key(p)], 2));
    if (!grade.checks.bears) grade.problems.push(`bears ${JSON.stringify(round(bears))} sheet ${JSON.stringify(sheet.bears)}`);
    if (!grade.checks.settlement) grade.problems.push(`net ${JSON.stringify(net)} sheet ${JSON.stringify(sheet.net)} missing ${applied.settlement.missingRates}`);
    grade.totals = { bears: round(bears), sheetBears: sheet.bears, net: round(net), sheetNet: sheet.net,
      days: [...new Set(applied.expenses.map(e => e.at.slice(0, 10)))].sort(), categories: Object.entries(applied.expenses.reduce<Record<string, number>>((all, e) => {
        all[e.category || '—'] = (all[e.category || '—'] ?? 0) + Object.values(e.paid).reduce((a, b) => a + b, 0) * rate(scenario, e.currency); return all;
      }, {})).map(([c, v]) => [c, Math.round(v)]) };
  } else {
    const want = expectedTotals(scenario);
    const tolerance = unit * Math.max(2, (scenario.expenses?.length ?? 0)) + (scenario.rates ? 0.002 * Object.values(want.paid).reduce((a, b) => a + b, 0) : 0);
    const names = new Set([...Object.keys(want.paid), ...Object.keys(want.bears), ...Object.keys(paid), ...Object.keys(bears)]);
    grade.checks.paid = [...names].every(n => near(paid[n] ?? 0, want.paid[n] ?? 0, tolerance));
    grade.checks.bears = [...names].every(n => near(bears[n] ?? 0, want.bears[n] ?? 0, tolerance));
    if (!grade.checks.paid) grade.problems.push(`paid ${JSON.stringify(round(paid))} want ${JSON.stringify(round(want.paid))}`);
    if (!grade.checks.bears) grade.problems.push(`bears ${JSON.stringify(round(bears))} want ${JSON.stringify(round(want.bears))}`);
    // Each expected row is one expense on its day (and minute) with its amount in the comparison currency.
    const left = [...applied.expenses];
    const missing: string[] = [];
    for (const row of scenario.expenses ?? []) {
      const amount = Number(row.amount) * rate(scenario, row.currency);
      const index = left.findIndex(e => e.at.startsWith(row.date) && (!row.time || e.at.slice(11, 16) === row.time)
        && near(Object.values(e.paid).reduce((a, b) => a + b, 0) * rate(scenario, e.currency), amount, unit + 0.002 * amount));
      if (index < 0) missing.push(`${row.date}${row.time ? ` ${row.time}` : ''} ${row.amount} ${row.currency}`); else left.splice(index, 1);
    }
    grade.checks.rows = !missing.length && !left.length;
    if (missing.length) grade.problems.push(`rows missing ${missing.join('; ')}`);
    if (left.length) grade.problems.push(`rows extra ${left.map(e => `${e.at} ${e.merchant} ${JSON.stringify(e.paid)} ${e.currency}`).join('; ')}`);
    if (scenario.skipped !== undefined) {
      grade.checks.skipped = grade.skipped === scenario.skipped;
      if (!grade.checks.skipped) grade.problems.push(`${grade.skipped} skipped rows, expected ${scenario.skipped}: ${JSON.stringify(run.card?.unrecognized)}`);
    }
    if (scenario.plans !== undefined) {
      grade.checks.plans = applied.plans.length === scenario.plans;
      if (!grade.checks.plans) grade.problems.push(`${applied.plans.length} plans`);
    }
    grade.checks.settlement = applied.settlement.missingRates.length === 0;
    if (!grade.checks.settlement) grade.problems.push(`settlement missing rates ${applied.settlement.missingRates}`);
  }
  grade.pass = run.status === 'complete' && Object.values(grade.checks).every(Boolean);
}

// Synthetic runs are saved whole; the real sheet only as its aggregates.
save(join(out, 'raw.json'), JSON.stringify({ date: new Date().toISOString(), model: model.id, command, repeats, work, runs: runs.map(run => {
  const scenario = cases.find(c => c.id === run.id)!;
  const grade = grades.find(g => g.id === run.id && g.attempt === run.attempt)!;
  if (scenario.real) return { id: run.id, attempt: run.attempt, status: run.status, reads: run.reads, cards: run.cards, durationMs: run.durationMs, error: run.error, grade };
  const path = join(work, 'applied', `${run.id}#${run.attempt}.json`);
  return { ...run, grade, applied: existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : undefined };
}) }, null, 1));
const yes = (runs: Grade[], check: string) => (runs.some(g => check in g.checks) ? `${runs.filter(g => g.checks[check]).length}/${runs.length}` : '—');
const table = selected.map(scenario => {
  const g = grades.filter(x => x.id === scenario.id);
  return `| ${scenario.id} | ${scenario.real ? 'real trip sheet (private)' : scenario.file} | ${yes(g, 'imported')} | ${yes(g, 'people')} | ${yes(g, 'rows')} | ${yes(g, 'paid')} | ${yes(g, 'bears')} | ${yes(g, 'settlement')} | ${yes(g, 'skipped')} | ${g.map(x => x.expenses).join('/')} | ${g.filter(x => x.pass).length}/${g.length} |`;
});
const failures = grades.filter(g => !g.pass).map(g => `- ${g.id}#${g.attempt}: ${g.problems.join('; ').slice(0, 1200)}`);
const real = grades.filter(g => g.totals).map(g => `- ${g.id}#${g.attempt}: ${JSON.stringify(g.totals)}`);
save(join(out, 'summary.md'), `# File import applied (parse → card → Import → ledger)

Date: ${new Date().toISOString()}
Model: ${model.id}
Command (Packages/Harness): \`${command}\`

Each run: the app's parser reads the file and writes the attachment preview (ImportEvalBridge parse stage: \`TableFile.read\`, \`MessageFiles.preview\`); a production turn (\`runTurn\`, code mode on QuickJS, \`attachedFiles\` on) pages the parsed rows with \`read_file\` and proposes the card; the app accepts the card with \`acceptImport\` on a fresh store (apply stage) after setting the file's rates, and the ledger it leaves is graded. ${repeats} runs per case.

Checks: Import succeeds; the ledger has exactly the expected people; every expected row is one expense on its day (and minute when the file has one) with its amount, and no other expenses; what each person paid and bears matches the file (in the comparison currency, one minor unit per row of rounding, 0.2% for rows the file converted); the settlement has every rate; the skipped-row count. The real sheet is graded against its own summary rows (这趟总花费 and 最终净额 per person, within ¥2).

| Case | File | Imported | People | Rows | Paid | Bears | Settlement | Skipped | Expenses | Pass |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
${table.join('\n')}

Total: ${grades.filter(g => g.pass).length}/${grades.length}

${failures.length ? `## Failures\n\n${failures.join('\n')}\n` : ''}${real.length ? `\n## Real sheet totals\n\n${real.join('\n')}\n` : ''}`);
console.log(readFileSync(join(out, 'summary.md'), 'utf8'));
