import { isLedgerDay, parseExpenseDate } from '../../src/tools/support/dates.ts';
import { type Fixture, Mismatch } from './support.ts';

export function checkDates(fixture: Fixture): string[] {
  const m = new Mismatch();
  for (const [zone, table] of Object.entries(fixture.dates.expense as Record<string, Record<string, number | null>>)) {
    for (const [raw, expected] of Object.entries(table)) {
      if (expected !== null && expected < Date.UTC(1583, 0, 1)) continue;
      m.equal(`expense date ${JSON.stringify(raw)} in ${zone}`, parseExpenseDate(raw, zone), expected);
    }
  }
  for (const [raw, expected] of Object.entries(fixture.dates.ledgerDay as Record<string, boolean>)) {
    m.equal(`ledger day ${JSON.stringify(raw)}`, isLedgerDay(raw), expected);
  }
  return m.failures;
}
