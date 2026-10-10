import assert from 'node:assert/strict';
import { test } from 'node:test';
import { ledgerSections } from '../src/ledger/context.ts';
import type { LedgerFacts, LedgerReader, Row } from '../src/ports.ts';
import { validateTool } from '../src/tools/validate.ts';

const env = { actorId: 'A1', now: Date.parse('2026-10-02T12:00:00+09:00'), locale: 'zh-CN', timeZone: 'Asia/Tokyo' };
function fixture(participants: Row[]) {
  const ledger = { id: 'L1', name: '冲绳', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null,
    archivedAt: null, startsOn: '2026-10-01', endsOn: '2026-10-05', timeZone: 'Asia/Tokyo' };
  const facts: LedgerFacts = { ledger, participants, members: [{ actorId: 'A1', participantId: 'P1' }],
    exchangeRates: [], places: [], expenses: [], transfers: [], plans: [] };
  const reader: LedgerReader = {
    ledgerFacts: async () => facts, activeLedgers: async () => [ledger], ledger: async () => ledger,
    profile: async () => ({ displayName: '我' }), conversation: async () => ({ id: 'C1', scope: 'ledger', ledgerId: 'L1' }),
    pendingReceiptIds: async () => [], receipt: async () => null, chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
  };
  return { reader, env, conversationId: 'C1' };
}
const companion = { id: 'P1', name: '我', isGuest: 0 };
const guest = { id: 'P2', name: '小林', isGuest: 1 };
const bill = { merchant: '晚饭', amount: '3000', currency: 'JPY', payer: '我' };

test('Swift and sync string flags keep past guests out of travel headcounts and default splits', async () => {
  const people = [{ ...companion, isGuest: '0' }, { ...guest, isGuest: '1' }];
  const context = fixture(people);
  const sections = await ledgerSections(context.reader, env, 'L1', 'C1');
  assert.ok(sections.overview.includes('<members>我</members>'));
  assert.ok(sections.overview.includes('<guests>小林</guests>'));
  const onlyGuest = fixture([people[1]!]);
  assert.deepEqual(await validateTool('propose_expense', { ...bill, payer: '小林' }, onlyGuest), { error: '账单项目不能为空' });
});

test('a named outsider needs an explicit guest declaration, and cards do not mutate the roster', async () => {
  const people = [companion];
  const context = fixture(people);
  assert.deepEqual(await validateTool('propose_expense', { ...bill, consumers: ['我', '小林'] }, context), { error: '找不到成员「小林」' });
  assert.deepEqual(await validateTool('propose_expense', { ...bill, guests: ['小林'], consumers: ['我', '小林'] }, context), { kind: 'proposal', targetLedgerId: null });
  assert.equal(people.length, 1);
  assert.deepEqual(await validateTool('propose_expense', { ...bill, guests: ['小林'] }, context), { error: '来宾「小林」还没有选择付款或分摊' });
  assert.deepEqual(await validateTool('propose_expense', { ...bill, guests: ['小林'], payer: '小林', consumers: ['我'] }, context), { kind: 'proposal', targetLedgerId: null });
  for (const guests of [[''], ['小林', ' 小林 ']]) {
    assert.deepEqual(await validateTool('propose_expense', { ...bill, guests }, context), { error: '来宾名字不能为空或重复' });
  }
});

test('past guests cannot become default consumers but remain available for expenses and repayments', async () => {
  const context = fixture([guest]);
  assert.deepEqual(await validateTool('propose_expense', { ...bill, payer: '小林' }, context), { error: '账单项目不能为空' });
  assert.deepEqual(await validateTool('propose_expense', { ...bill, payer: '小林', consumers: ['小林'] }, context), { kind: 'proposal', targetLedgerId: null });
  assert.deepEqual(await validateTool('propose_expense', { ...bill, payer: '小林', guests: ['小林'] }, context), { error: '账单项目不能为空' });
  assert.deepEqual(await validateTool('propose_repayment', { from: '小林', to: '我', amount: '1500', currency: 'JPY' }, fixture([companion, guest])), { kind: 'repayment', targetLedgerId: null });
});

test('planning context separates companions from past guests without losing their names', async () => {
  const { reader } = fixture([companion, guest, { id: 'P3', name: '小雨', isGuest: true }]);
  const sections = await ledgerSections(reader, env, 'L1', 'C1');
  assert.ok(sections.overview.includes('<members>我</members>'));
  assert.ok(sections.overview.includes('<guests>小林, 小雨</guests>'));
  const result = await validateTool('propose_expense', { ...bill, consumers: ['小林'] }, fixture([companion, guest, { id: 'P3', name: '小林' }]));
  assert.deepEqual(result, { error: '有多位「小林」，请用不同的昵称区分' });
});
