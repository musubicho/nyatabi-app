import assert from 'node:assert/strict';
import { test } from 'node:test';

import { cardSummary } from '../src/ledger/context.ts';
import { toolDefinitions } from '../src/scenes/index.ts';
import { proposeImportTool } from '../src/tools/proposeImport.ts';
import { ProposalFailure } from '../src/tools/support/parse.ts';
import type { CardContext } from '../src/tools/support/sceneTool.ts';
import { analysisContext, analysisFacts } from './support/analysisFacts.ts';

const trip = () => { const facts = analysisFacts(); Object.assign(facts.ledger, { startsOn: '2026-09-10', endsOn: '2026-09-15' }); return facts; };

async function propose(args: Record<string, unknown>, scope: 'home' | 'ledger' = 'ledger', facts = analysisFacts()) {
  const { reader, env } = analysisContext(facts);
  const context = { scope, ledgerId: scope === 'ledger' ? '1' : null, reader, env, conversationId: '2' } as CardContext;
  try { return await proposeImportTool.card!({ file: 'F1', ...args }, context); } catch (error) {
    if (error instanceof ProposalFailure) return { error: error.message };
    throw error;
  }
}
const error = async (...args: Parameters<typeof propose>) => ((await propose(...args)) as { error?: string }).error ?? '';

const splitwise = [
  { row: 2, merchant: 'Ichiran', amount: '2980', currency: 'JPY', payer: 'Innei', occurred_at: '2026-09-12', consumers: ['Innei', 'Alice'] },
  { row: 3, merchant: 'Hotel', amount: '30000', currency: 'JPY', payer: 'Alice', occurred_at: '2026-09-12T15:00',
    shares: [{ member: 'Innei', amount: '20000' }, { member: 'alice', amount: '10000' }], category: 'lodging' },
];
const newLedger = { name: 'Osaka', currency: 'JPY', members: ['Alice'], myName: 'Innei', startsOn: '2026-09-10', endsOn: '2026-09-15', timeZone: 'Asia/Tokyo' };

test('an import into a new trip checks every row against the people it will create', async () => {
  assert.deepEqual(await propose({ new_ledger: newLedger, expenses: splitwise, plans: [{ row: 9, kind: 'sight', title: 'Fushimi Inari', startDate: '2026-09-13', startTime: '09:00' }],
    unrecognized: [{ row: 5, reason: 'Repayment' }] }, 'home'), { kind: 'importProposal', targetLedgerId: null });
  assert.match(await error({ new_ledger: { ...newLedger, myName: undefined }, expenses: splitwise }, 'home'), /myName/);
});

test('a bad row is named by index and source row, so the script can fix it', async () => {
  const rows = [splitwise[0], { ...splitwise[1], shares: [{ member: 'Innei', amount: '20000' }, { member: 'Alice', amount: '9999' }] }];
  assert.match(await error({ new_ledger: newLedger, expenses: rows }, 'home'), /^expenses\[1\] \(row 3\): /);
  assert.match(await error({ new_ledger: newLedger, expenses: [{ ...splitwise[0], payer: 'Carol' }] }, 'home'), /^expenses\[0\] \(row 2\): .*Carol/);
  assert.match(await error({ new_ledger: newLedger, expenses: [{ ...splitwise[0], occurred_at: '12/09/2026' }] }, 'home'), /^expenses\[0\]/);
  assert.match(await error({ new_ledger: newLedger, expenses: [{ ...splitwise[0], amount: '29.805' }] }, 'home'), /^expenses\[0\]/);
  assert.match(await error({ new_ledger: newLedger, expenses: [], plans: [{ row: 4, kind: 'sight', title: 'Kyoto', startDate: '2026-10-01' }] }, 'home'), /^plans\[0\] \(row 4\)/);
});

test('an import into an existing ledger uses its members and its own chat', async () => {
  const rows = [{ merchant: 'Lunch', amount: '120', currency: 'CNY', payer: 'Bob', occurred_at: '2026-10-01' }];
  assert.deepEqual(await propose({ expenses: rows }), { kind: 'importProposal', targetLedgerId: null });
  assert.deepEqual(await propose({ ledger: 'Analysis trip', expenses: rows }, 'home'), { kind: 'importProposal', targetLedgerId: '1' });
  assert.match(await error({ expenses: rows }, 'home'), /new_ledger, or ledger/);
  assert.match(await error({ ledger: 'Analysis trip', expenses: rows }), /own ledger/);
  assert.match(await error({ expenses: [{ ...rows[0], payer: 'Innei' }] }), /Innei/);
  assert.match(await error({ expenses: rows, plans: [{ kind: 'sight', title: 'Zoo' }] }), /Plans need a trip/);
  assert.deepEqual(await propose({ expenses: [], plans: [{ kind: 'sight', title: 'Zoo', startDate: '2026-09-11' }] }, 'ledger', trip()), { kind: 'importProposal', targetLedgerId: null });
  const archived = analysisFacts();
  archived.ledger.archivedAt = '2026-10-05 00:00:00.000';
  assert.match(await error({ expenses: rows }, 'ledger', archived), /read-only/);
  assert.match(await error({ expenses: [] }), /Nothing to import/);
});

test('the import card is a script function only, summarized in <cards>', () => {
  for (const kind of ['home', 'ledger', 'trip'] as const) {
    assert.ok(!toolDefinitions(kind, false, false, false, 'classic').some(tool => tool.name === 'propose_import'), kind);
    assert.match(toolDefinitions(kind, false, false, false, 'code').find(tool => tool.name === 'repl')!.description, /propose_import\(args/);
  }
  assert.equal(cardSummary('importProposal', JSON.stringify({ new_ledger: newLedger, expenses: splitwise, unrecognized: [{ row: 5, reason: 'x' }] })),
    '2 expenses, 0 plans, 1 rows skipped → new ledger Osaka');
});
