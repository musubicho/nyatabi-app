import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { LedgerReader, Row } from '../src/ports.ts';
import { toolDefinitions } from '../src/tools/definitions.ts';
import { validateTool } from '../src/tools/validate.ts';

const ledger: Row = {
  id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo',
};

function reader(plans: Row[] = [], scope = 'ledger', dates = true): LedgerReader {
  const current = dates ? ledger : { ...ledger, startsOn: null, endsOn: null };
  return {
    ledgerFacts: async () => ({ ledger: current, exchangeRates: [], participants: [], members: [], places: [], expenses: [], transfers: [], plans }),
    activeLedgers: async () => [current], ledger: async () => current, profile: async () => null,
    conversation: async id => ({ id, scope, ledgerId: scope === 'ledger' ? 'L1' : null, referenceConversationId: null, referenceUntil: null }),
    pendingReceiptIds: async () => [], receipt: async () => null, referenceMessages: async () => [], proposalCards: async () => [],
  };
}

const env = { now: Date.parse('2026-09-30T12:00:00+09:00'), locale: 'en-US', timeZone: 'Asia/Shanghai', actorId: 'A1' };
const propose = (args: unknown, source = reader()) => validateTool('propose_plans', args, { reader: source, env, conversationId: 'C1' });
const idea = (title: string, extra: Record<string, unknown> = {}) => ({ kind: 'sight', title, place: { name: title, area: '本部' }, ...extra });

test('propose_plans is offered only in the ledger chat', () => {
  assert.ok(toolDefinitions('ledger').some(tool => tool.name === 'propose_plans'));
  assert.ok(!toolDefinitions('home').some(tool => tool.name === 'propose_plans'));
});

test('ideas and dated plans inside the trip become a plan card', async () => {
  assert.deepEqual(await propose({ plans: [idea('美ら海水族馆', { note: '最后入馆 17:30' }), idea('古宇利岛', { startDate: '2027-01-11', startTime: '09:30' })] }),
    { kind: 'planProposal', targetLedgerId: null });
});

test('a plan card is refused in the home chat', async () => {
  assert.deepEqual(await propose({ plans: [idea('美ら海水族馆')] }, reader([], 'home')), { error: '卡片内容无法解析' });
});

test('kinds, dates and times must be well formed', async () => {
  assert.deepEqual(await propose({ plans: [{ kind: 'museum', title: 'x' }] }), { error: '行程类型无效：museum' });
  assert.deepEqual(await propose({ plans: [idea(' ')] }), { error: '行程标题不能为空' });
  assert.deepEqual(await propose({ plans: [idea('x', { startDate: '2027/01/10' })] }), { error: '日期无效：2027/01/10' });
  assert.deepEqual(await propose({ plans: [idea('x', { startDate: '2027-01-10', startTime: '25:00' })] }), { error: '时刻无效：25:00' });
  assert.deepEqual(await propose({ plans: [idea('x', { startTime: '09:00' })] }), { error: '「x」有时刻但没有日期' });
  assert.deepEqual(await propose({ plans: [idea('x', { startDate: '2027-01-11', endDate: '2027-01-10' })] }), { error: '「x」结束早于开始' });
});

test('dated plans must fall inside the trip', async () => {
  assert.deepEqual(await propose({ plans: [idea('x', { startDate: '2027-01-13' })] }), { error: '「x」不在行程日期 2027-01-08 至 2027-01-12 之内' });
  assert.deepEqual(await propose({ plans: [idea('x', { startDate: '2027-01-13' })] }, reader([], 'ledger', false)), { kind: 'planProposal', targetLedgerId: null });
});

test('a plan already in the trip or repeated in the card is refused', async () => {
  const existing = [{ id: 'P1', title: '美ら海水族馆', deletedAt: null }, { id: 'P2', title: '浅草寺', deletedAt: '2026-10-01' }];
  assert.deepEqual(await propose({ plans: [idea(' 美ら海水族馆 ')] }, reader(existing)), { error: '「美ら海水族馆」已经在行程里' });
  assert.deepEqual(await propose({ plans: [idea('浅草寺')] }, reader(existing)), { kind: 'planProposal', targetLedgerId: null });
  assert.deepEqual(await propose({ plans: [idea('Kouri'), idea('kouri')] }), { error: '「kouri」在卡片里重复了' });
});

test('a card holds one to eight plans', async () => {
  assert.deepEqual(await propose({ plans: [] }), { error: '一张行程卡片放 1 到 8 条' });
  assert.deepEqual(await propose({ plans: Array.from({ length: 9 }, (_, i) => idea(`景点 ${i}`)) }), { error: '一张行程卡片放 1 到 8 条' });
});

test('a same-day end time is fine, but it must not come before the start, and a stay needs a later checkout', async () => {
  assert.deepEqual(await propose({ plans: [idea('x', { startDate: '2027-01-10', startTime: '10:00', endTime: '12:00' })] }), { kind: 'planProposal', targetLedgerId: null });
  assert.deepEqual(await propose({ plans: [idea('x', { startDate: '2027-01-10', startTime: '12:00', endTime: '10:00' })] }), { error: '「x」结束早于开始' });
  assert.deepEqual(await propose({ plans: [idea('x', { kind: 'lodging', startDate: '2027-01-10', endDate: '2027-01-10' })] }), { error: '「x」退房要晚于入住' });
});
