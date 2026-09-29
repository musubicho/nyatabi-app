import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { test } from 'node:test';

import { expenseJournal, JournalError, transferJournal, type JournalEntry, type Row } from '../src/journal.ts';

const fixturesDir = resolve(import.meta.dirname, '../../LedgerKit/Tests/Fixtures/journal');

interface Fixture {
  name: string;
  input: { expense?: Row[]; expenseLine?: Row[]; lineConsumer?: Row[]; expensePayment?: Row[]; transfer?: Row[] };
  expected: { entries?: Array<{ participantId: string; currency: string; amountMinor: string }>; error?: string };
}

const sortKey = (entry: JournalEntry) => `${entry.participantId}\u0000${entry.currency}\u0000${entry.amountMinor}`;

const files = readdirSync(fixturesDir).filter((f) => f.endsWith('.json')).sort();

test('journal fixtures exist', () => assert.ok(files.length > 0));

for (const file of files) {
  test(`journal fixture ${file}`, () => {
    const fixture = JSON.parse(readFileSync(resolve(fixturesDir, file), 'utf8')) as Fixture;
    let actual: JournalEntry[] = [];
    let thrown: JournalError | undefined;
    try {
      actual = fixture.input.transfer
        ? transferJournal(fixture.input.transfer[0])
        : expenseJournal({
            expense: fixture.input.expense![0],
            expenseLine: fixture.input.expenseLine!,
            lineConsumer: fixture.input.lineConsumer ?? [],
            expensePayment: fixture.input.expensePayment!,
          });
    } catch (error) {
      if (!(error instanceof JournalError)) throw error;
      thrown = error;
    }

    if (fixture.expected.error) {
      assert.equal(thrown?.kind, fixture.expected.error, fixture.name);
      return;
    }
    assert.equal(thrown, undefined, fixture.name);
    const expected = fixture.expected.entries!.map((e) => ({ participantId: e.participantId, currency: e.currency, amountMinor: BigInt(e.amountMinor) }));
    assert.deepEqual(actual.map(sortKey).sort(), expected.map(sortKey).sort(), fixture.name);
  });
}
