import { readFileSync } from 'node:fs';

type Usage = { input: number; cacheRead: number; cacheWrite: number; output: number };
type Row = { record?: { usage: Usage; searches: number; ttftMs: number | null; durationMs: number | null } };

const USD_PER_MILLION: Record<string, Usage> = {
  'deepseek-flash': { input: 0.30, cacheRead: 0.006, cacheWrite: 0.30, output: 1.20 },
  'anthropic/claude-haiku-5.5': { input: 0.10, cacheRead: 0.01, cacheWrite: 0.125, output: 0.50 },
};

const quantile = (values: number[], q: number) => {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.floor(q * (sorted.length - 1))] ?? NaN;
};

for (const path of process.argv.slice(2)) {
  const raw = JSON.parse(readFileSync(path, 'utf8')) as { model: string; rows: Row[] };
  const all = raw.rows.flatMap(row => (row.record ? [row.record] : []));
  const calls = all.filter(r => !r.searches && r.ttftMs !== null && r.durationMs !== null) as (Row['record'] & { ttftMs: number; durationMs: number })[];
  const sum = (key: keyof Usage) => calls.reduce((total, r) => total + r.usage[key], 0);
  const price = USD_PER_MILLION[raw.model];
  const cost = price ? (Object.keys(price) as (keyof Usage)[]).reduce((total, key) => total + sum(key) * price[key], 0) / 1e6 : NaN;
  const ttft = calls.map(r => r.ttftMs);
  const throughput = calls.filter(r => r.usage.output > 50).map(r => r.usage.output / (r.durationMs / 1000));
  console.log(JSON.stringify({
    model: raw.model, calls: calls.length, searchCalls: all.filter(r => r.searches).length, failedCalls: all.filter(r => !r.searches && r.ttftMs === null).length,
    ttftMs: { p50: quantile(ttft, 0.5), p90: quantile(ttft, 0.9) },
    callMs: { p50: quantile(calls.map(r => r.durationMs), 0.5), p90: quantile(calls.map(r => r.durationMs), 0.9) },
    totalSeconds: Math.round(calls.reduce((total, r) => total + r.durationMs, 0) / 100) / 10,
    outputTokensPerSecond: { p50: Math.round(quantile(throughput, 0.5)), p90: Math.round(quantile(throughput, 0.9)) },
    tokens: { input: sum('input'), cacheRead: sum('cacheRead'), cacheWrite: sum('cacheWrite'), output: sum('output') },
    costUsd: Math.round(cost * 10000) / 10000,
  }));
}
