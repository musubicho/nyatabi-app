// The bookkeeping scenario judged by the entry, not the text: each dictated "record this" line (scenario/entries.json, 33 of
// s01–s40) goes to 饭团's expense form turn (assistLedgerForm, as Siri's spoken expense does), and the drafted card is
// checked: amount, currency, payer, who shares it, who treats, and the merchant. The same line is sent as each source wrote
// it: the reference (what was said), Typeless, and the on-device pipelines.
// Usage: node evals/dictation/entry.ts <scenario-manifest> <run-dir> <results-dir> <source>...   (source "gold" = the reference)
// Model from the environment (EVAL_MODEL, EVAL_BASE_URL, EVAL_API_KEY, EVAL_API; see evals/support.ts). ENTRY_JOBS (default 6);
// ENTRY_RUNS (default 3): the turn is not deterministic, so each line is drafted that many times and the counts are summed.
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import type { LedgerReader } from '../../src/ports.ts';
import { assistLedgerForm } from '../../src/turn.ts';
import { MemoryStore } from '../../test/support/memoryStore.ts';
import { model, requireKey, save } from '../support.ts';

interface Expect { amount: number | number[]; payer: string; consumers: string[] | 'any'; treat?: string; merchant?: string[] }
interface Clip { id: string; bucket: string; ref: string; typeless: string }

const [manifestPath, runDir, outDir, ...sources] = process.argv.slice(2);
if (!manifestPath || !runDir || !outDir || !sources.length) throw new Error('usage: entry.ts <manifest> <run-dir> <results-dir> <source>...');
const here = import.meta.dirname;
const expects = JSON.parse(readFileSync(join(here, 'scenario', 'entries.json'), 'utf8')) as Record<string, Expect>;
const clips = (JSON.parse(readFileSync(manifestPath, 'utf8')).clips as Clip[]).filter((clip) => expects[clip.id]);
const gold = JSON.parse(readFileSync(join(dirname(manifestPath), 'gold.json'), 'utf8')) as Record<string, { gold: string }>;
const jobs = Number(process.env.ENTRY_JOBS ?? 6);
const runs = Number(process.env.ENTRY_RUNS ?? 3);
const key = (source: string, clip: string, run: number) => [model.id, source, clip, run].join('|');

const ledgers: Record<string, { name: string; currency: string; people: string[] }> = {
  osaka: { name: '大阪 · 在路上', currency: 'JPY', people: ['innei', 'nuka', 'razumi'] },
  hangzhou: { name: '杭州周末', currency: 'CNY', people: ['innei', '娜娜', '老王', '佳佳'] },
};

function text(source: string, clip: Clip): string | undefined {
  if (source === 'gold') return gold[clip.id]?.gold;
  if (source === 'typeless') return clip.typeless;
  const path = join(runDir, source + '.jsonl');
  if (!existsSync(path)) throw new Error('no ' + path);
  const row = readFileSync(path, 'utf8').trim().split('\n').map((line) => JSON.parse(line)).find((entry) => entry.id === clip.id);
  return row?.text ?? undefined;
}

async function draft(clip: Clip, input: string) {
  const book = ledgers[clip.bucket];
  const ledger = { id: 'L1', name: book.name, defaultCurrency: book.currency, settlementCurrency: 'CNY', deletedAt: null, archivedAt: null,
    note: null, startsOn: '2026-12-28', endsOn: '2027-01-01', timeZone: clip.bucket === 'osaka' ? 'Asia/Tokyo' : 'Asia/Shanghai' };
  const participants = book.people.map((name, index) => ({ id: 'U' + (index + 1), name, deletedAt: null }));
  const facts = { ledger, exchangeRates: [], members: [{ participantId: 'U1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: [], participants };
  const drafts: any[] = [];
  const reader: LedgerReader = {
    ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => ({ displayName: 'innei' }),
    conversation: async () => { throw new Error('a form run reads no conversation'); },
    chatHistory: async () => { throw new Error('a form run reads no history'); }, referenceMessages: async () => [], proposalCards: async () => [],
  } as LedgerReader;
  const host = { store: new MemoryStore('C1'), fetch, reader, usage: () => {}, emit: (event: any) => { if (event.type === 'expense_draft') drafts.push(event.draft); } };
  const env = { now: Date.parse('2026-12-30T20:00:00+09:00'), locale: 'zh-CN', timeZone: ledger.timeZone, actorId: 'A1' };
  const started = Date.now();
  await assistLedgerForm(host as any, { kind: 'expense', conversationId: 'S1', knowsMe: true, history: [], model, apiKey: requireKey(), env, ledgerId: 'L1',
    form: null, text: input, images: [] } as any).result;
  return { card: drafts.at(-1), ms: Date.now() - started };
}

const sameSet = (a: string[] = [], b: string[] = []) => a.length === b.length && a.every((name) => b.includes(name));
function check(expect: Expect, card: any, book: string) {
  const amounts = Array.isArray(expect.amount) ? expect.amount : [expect.amount];
  // A treat says who it is for; the sharers are not checked then.
  const consumers = expect.consumers === 'any' || Boolean(expect.treat) || sameSet(card?.consumers ?? [card?.payer], expect.consumers);
  const merchant = !expect.merchant || expect.merchant.some((key) => String(card?.merchant ?? '').toLowerCase().includes(key.toLowerCase()));
  const checks = {
    drafted: Boolean(card),
    amount: amounts.includes(Number(card?.amount)),
    currency: card?.currency === ledgers[book].currency,
    payer: expect.payer === 'any' || card?.payer === expect.payer,
    consumers,
    treat: expect.treat ? card?.treat?.by === expect.treat : true,
  };
  return { checks, entry: Object.values(checks).every(Boolean), merchant };
}

const cachePath = join(runDir, 'entries.json');
const cache: Record<string, { input: string; card: any; ms: number }> = existsSync(cachePath) ? JSON.parse(readFileSync(cachePath, 'utf8')) : {};
const todo = sources.flatMap((source) => clips.flatMap((clip) => Array.from({ length: runs }, (_, run) => ({ source, clip, run, input: text(source, clip) ?? '' }))))
  .filter((task) => task.input && cache[key(task.source, task.clip.id, task.run)]?.input !== task.input);
let next = 0;
await Promise.all(Array.from({ length: jobs }, async () => {
  while (next < todo.length) {
    const task = todo[next++];
    try {
      cache[key(task.source, task.clip.id, task.run)] = { input: task.input, ...(await draft(task.clip, task.input)) };
    } catch (error) {
      console.error(task.source, task.clip.id, String(error).slice(0, 200));
    }
    if (next % 20 === 0) { writeFileSync(cachePath, JSON.stringify(cache, null, 1)); console.log(`${next}/${todo.length}`); }
  }
}));
writeFileSync(cachePath, JSON.stringify(cache, null, 1));

const fields = ['drafted', 'amount', 'currency', 'payer', 'consumers', 'treat'] as const;
const raw: any[] = [];
const lines = ['| Source | Entries right | Payer | Shared by | Amount | Treat | Merchant named | Wrong (line × runs) |', '|---|---|---|---|---|---|---|---|'];
for (const source of sources) {
  const rows = clips.flatMap((clip) => Array.from({ length: runs }, (_, run) => {
    const hit = cache[key(source, clip.id, run)];
    const result = check(expects[clip.id], hit?.card, clip.bucket);
    raw.push({ source, clip: clip.id, run, ...result.checks, entry: result.entry, merchant: result.merchant, ms: hit?.ms });
    return { clip, ...result };
  }));
  const count = (field: (typeof fields)[number]) => rows.filter((row) => row.checks[field]).length;
  const misses = new Map<string, number>();
  for (const row of rows) if (!row.entry) misses.set(row.clip.id, (misses.get(row.clip.id) ?? 0) + 1);
  const wrong = [...misses].map(([clip, n]) => `${clip} ×${n}`);
  const pct = (n: number) => `${n}/${rows.length} (${Math.round((100 * n) / rows.length)}%)`;
  lines.push(`| ${source} | ${pct(rows.filter((row) => row.entry).length)} | ${count('payer')} | ${count('consumers')} | ${count('amount')} | ${count('treat')} | ${rows.filter((row) => row.merchant).length} | ${wrong.join('; ')} |`);
}
mkdirSync(outDir, { recursive: true });
save(join(outDir, 'raw.json'), { model: model.id, date: new Date().toISOString(), runs, sources, rows: raw });
writeFileSync(join(outDir, 'summary.md'), [
  '# Dictation bench: bookkeeping scenario judged by the entry', '',
  `- Date: ${new Date().toISOString().slice(0, 10)}`, `- Model: ${model.id} (饭团's expense form turn, assistLedgerForm)`,
  `- Lines: ${clips.length} × ${runs} runs of the "record this" lines of s01–s40 (scenario/entries.json); entry right = drafted with the right amount, currency, payer, sharers and treat`,
  `- Command: \`node evals/dictation/entry.ts <bench>/scenario/manifest.json <bench>/runs/2026-12-30-dictation-scenario <results-dir> ${sources.join(' ')}\``, '',
  ...lines, '',
].join('\n'));
console.log(lines.join('\n'));
