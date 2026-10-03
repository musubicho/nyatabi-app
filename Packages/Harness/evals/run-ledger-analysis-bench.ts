import { createHash } from 'node:crypto';
import { benchmark, fixture } from './ledger-analysis-bench.ts';
import { analysisContext } from '../test/support/analysisFacts.ts';
import { queryExpenses } from '../src/tools/expenses.ts';
import { save } from './support.ts';
const rows = [];
for (const count of [100, 1000, 10000]) {
  const result = await benchmark(count, undefined, 'borne', text => createHash('sha256').update(text, 'utf8').digest('hex'));
  rows.push({ ...result, processMaxRSSBytes: process.resourceUsage().maxRSS * 1024 });
}
const context = analysisContext(fixture(10000));
const controller = new AbortController();
const started = performance.now();
setTimeout(() => controller.abort(), 5);
let canceled = false;
try { await queryExpenses({ view: 'summary' }, { ...context, signal: controller.signal }); } catch { canceled = controller.signal.aborted; }
const output = process.argv[2] ?? 'evals/results/2026-10-04-ledger-analysis-performance/node.json';
save(output, { runtime: process.version, platform: process.platform, date: new Date().toISOString(), rows, cancellation: { canceled, elapsedMs: performance.now() - started } });
console.log(JSON.stringify(rows));
