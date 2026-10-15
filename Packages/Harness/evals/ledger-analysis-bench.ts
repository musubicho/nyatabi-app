import { queryExpenses } from '../src/tools/expenses.ts';
import { analysisContext, analysisFacts, expense } from '../test/support/analysisFacts.ts';
import { resultText, utf8 } from '../src/tools/support/readResult.ts';

export function fixture(count: number) {
  const facts = analysisFacts();
  facts.expenses = Array.from({ length: count }, (_, i) => {
    const row = expense(String(1000 + i), '10000');
    row.lines.push({ id: `${1000 + i}2`, kind: 'tax', amountMinor: '1000', sortOrder: '1', splitRule: 'proportional' },
      { id: `${1000 + i}3`, kind: 'discount', amountMinor: '-500', sortOrder: '2', splitRule: 'proportional' });
    return row;
  });
  return facts;
}

/** Native runner supplies a Swift string callback to measure crossing the JSC bridge plus decoding. */
export async function benchmark(count: number, readJSON?: () => string, kind: 'expense_total' | 'paid' | 'borne' = 'borne', digest?: (text: string) => string) {
  const serialized = readJSON ? null : JSON.stringify(fixture(count));
  const context = analysisContext();
  let readAndDecodeMs = 0, reads = 0;
  context.reader.ledgerFacts = async () => {
    const started = Date.now();
    const facts = JSON.parse(readJSON ? readJSON() : serialized!);
    readAndDecodeMs += Date.now() - started;
    reads++;
    return facts;
  };
  const phases: Record<string, number> = {};
  const started = Date.now();
  const result = await queryExpenses({ view: 'summary', measure: kind === 'expense_total' ? { kind } : { kind, participant_id: '11' } },
    { ...context, sha256: digest, profile: (phase, ms) => { phases[phase] = ms; } });
  const elapsedMs = Date.now() - started;
  if (result.matched_count !== count || !('totals_by_currency' in result) ||
      result.totals_by_currency[0].amount !== (count * (kind === 'borne' ? 52.5 : kind === 'paid' ? 100 : 105)).toFixed(2)) throw new Error('Incorrect benchmark total');
  return { count, kind, snapshot: result.snapshot, phases, elapsedMs, readAndDecodeMs, queryAndSnapshotMs: elapsedMs - readAndDecodeMs,
    factsReads: reads, returnedBytes: utf8(resultText(result)).length, totals: result.totals_by_currency };
}

Object.assign(globalThis, { ledgerAnalysisFixture: fixture, ledgerAnalysisBenchmark: benchmark });
