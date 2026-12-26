import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { LedgerReader, Row } from '../src/ports.ts';
import { chatFunctions } from '../src/scenes/index.ts';
import { validateTool } from './support/validateTool.ts';

const ledger: Row = {
  id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo',
};

function reader(plans: Row[] = [], scope = 'ledger', dates = true, alternatives: Row[] = []): LedgerReader {
  const current = dates ? ledger : { ...ledger, startsOn: null, endsOn: null };
  return {
    ledgerFacts: async () => ({ ledger: current, exchangeRates: [], participants: [], members: [], places: [], expenses: [], transfers: [], plans, alternatives }),
    activeLedgers: async () => [current], ledger: async () => current, profile: async () => null,
    conversation: async id => ({ id, scope, ledgerId: scope === 'ledger' ? 'L1' : null, referenceConversationId: null, referenceUntil: null }),
    chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
  };
}

const env = { now: Date.parse('2026-09-30T12:00:00+09:00'), locale: 'en-US', timeZone: 'Asia/Shanghai', actorId: 'A1' };
const propose = (args: unknown, source = reader()) => validateTool('propose_plans', args, { reader: source, env, conversationId: 'C1' });
const idea = (title: string, extra: Record<string, unknown> = {}) => ({ kind: 'sight', title, place: { name: title, area: '本部' }, ...extra });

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

const existing = (fields: Row): Row => ({
  id: String(fields.title) + String(fields.startDate ?? ''), ledgerId: 'L1', kind: 'sight', placeId: null, endPlaceId: null, startDate: null,
  startTime: null, endDate: null, endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null,
  createdAt: '2026-09-30 00:00:00.000', ...fields,
});
const trip = [
  existing({ title: '美ら海水族馆', startDate: '2027-01-10', startTime: '13:00' }),
  existing({ title: '古宇利岛', startDate: '2027-01-11' }),
  existing({ title: '国际通', startDate: '2027-01-08' }),
  existing({ title: '国际通', startDate: '2027-01-12' }),
  existing({ title: '首里城', startDate: '2027-01-09', canceledAt: '2026-10-01 00:00:00.000' }),
];
const change = (args: unknown) => validateTool('propose_plan_changes', args, { reader: reader(trip), env, conversationId: 'C1' });

test('trip chats offer propose_plan_changes and no longer say plans cannot change', async () => {
  const changes = chatFunctions('trip').find(tool => tool.definition.name === 'propose_plan_changes');
  assert.ok(changes);
  assert.ok(!chatFunctions('ledger').some(tool => tool.definition.name === 'propose_plan_changes'));
  const { chatSystemPrompt } = await import('../src/scenes/index.ts');
  assert.doesNotMatch(chatSystemPrompt('trip'), /cannot be changed/);
  assert.ok(chatSystemPrompt('trip', false, true, false, false, 'classic').includes(changes.definition.instructions!));
});

test('changes that name existing plans become one plan-changes card', async () => {
  assert.deepEqual(await change({ changes: [
    { plan: '美ら海水族馆', action: 'reschedule', startDate: '2027-01-11', startTime: '10:00' },
    { plan: '古宇利岛', action: 'cancel' },
    { plan: '国际通', date: '2027-01-12', action: 'edit_note', note: '买手信' },
    { plan: '首里城', action: 'restore' },
  ] }), { kind: 'planChanges', targetLedgerId: null });
});

test('plan changes are refused when the plan cannot be pinned down or the change is incomplete', async () => {
  const refused = async (item: Record<string, unknown>) => ((await change({ changes: [item] })) as { error: string }).error;
  assert.equal(await refused({ plan: '万座毛', action: 'cancel' }), '找不到行程「万座毛」，plan 只写 <plans> 里日期后面的标题');
  assert.equal(await refused({ plan: '1/11 Mon 古宇利岛', action: 'cancel' }), '找不到行程「1/11 Mon 古宇利岛」，plan 只写 <plans> 里日期后面的标题「古宇利岛」');
  assert.equal(await refused({ plan: '国际通', action: 'cancel' }), '有 2 个「国际通」，请用 date 写明是哪一天的');
  assert.equal(await refused({ plan: '古宇利岛', action: 'restore' }), '没有已取消的行程「古宇利岛」');
  assert.equal(await refused({ plan: '首里城', action: 'cancel' }), '找不到行程「首里城」，plan 只写 <plans> 里日期后面的标题');
  assert.equal(await refused({ plan: '古宇利岛', action: 'reschedule' }), '「古宇利岛」没有写改到什么时候');
  assert.equal(await refused({ plan: '古宇利岛', action: 'reschedule', startDate: '2027-02-01' }), '「古宇利岛」不在行程日期 2027-01-08 至 2027-01-12 之内');
  assert.equal(await refused({ plan: '古宇利岛', action: 'relocate', place: { name: ' ', area: '本部' } }), '「古宇利岛」的新地点不能为空');
  assert.equal(await refused({ plan: '古宇利岛', action: 'fly' }), '改动类型无效：fly');
  assert.deepEqual(await change({ changes: [{ plan: '古宇利岛', action: 'cancel' }, { plan: '古宇利岛 ', action: 'relocate', place: { name: '万座毛', area: '恩纳' } }] }),
    { error: '「古宇利岛」在卡片里重复了' });
});

// A chain's branches share a name: the branch and street address pin one shop, and a ref from a search attaches that exact place.
test('relocate takes a place with branch and address, and attaches it by ref', async () => {
  const shop = { name: '小白的东方烤乳猪', branch: '外贸路店', address: '三亚市天涯区外贸路8号', area: '三亚' };
  assert.deepEqual(await change({ changes: [{ plan: '古宇利岛', action: 'relocate', place: shop }] }), { kind: 'planChanges', targetLedgerId: null });
  const turn = { nearbySearched: true, places: [{ ref: 4, provider: 'apple' as const, placeId: 'apple-4', name: '小白的东方烤乳猪', latitude: 18.29, longitude: 109.5 }] };
  const attached = await validateTool('propose_plan_changes', { changes: [
    { plan: '美ら海水族馆', action: 'cancel' },
    { plan: '古宇利岛', action: 'relocate', place: { ...shop, ref: 4 } },
  ] }, { reader: reader(trip), env, conversationId: 'C1', turn }) as { places?: Record<string, unknown> };
  assert.deepEqual(Object.keys(attached.places ?? {}), ['changes/1/place']);
});

const backup = (title: string, planId = '古宇利岛2027-01-11', extra: Row = {}): Row => ({ id: `B-${title}`, planId, title, kind: 'sight', deletedAt: null, sortIndex: 0, ...extra });
const withBackups = (alternatives: Row[]) => (args: unknown) =>
  validateTool('propose_plan_changes', args, { reader: reader(trip, 'ledger', true, alternatives), env, conversationId: 'C1' });

test('backups can be added to a plan and swapped in on the same plan-changes card', async () => {
  const card = withBackups([backup('美ら海水族馆')]);
  assert.deepEqual(await card({ changes: [
    { plan: '国际通', date: '2027-01-12', action: 'add_alternative', title: '首里城', place: { name: '首里城', area: '那覇' }, note: '下雨时' },
    { plan: '古宇利岛', action: 'swap_alternative', alternative: '美ら海水族馆 ' },
  ] }), { kind: 'planChanges', targetLedgerId: null });
});

test('backup changes are refused when they cannot be applied', async () => {
  const refused = async (item: Record<string, unknown>, alternatives: Row[] = []) =>
    ((await withBackups(alternatives)({ changes: [item] })) as { error: string }).error;
  assert.equal(await refused({ plan: '古宇利岛', action: 'add_alternative', title: ' ' }), '「古宇利岛」的备选要写标题');
  assert.equal(await refused({ plan: '古宇利岛', action: 'add_alternative', title: 'x' }, [backup('a'), backup('b'), backup('c')]), '「古宇利岛」已经有 3 个备选了');
  assert.equal(await refused({ plan: '古宇利岛', action: 'swap_alternative', alternative: '首里城' }, [backup('美ら海水族馆')]), '「古宇利岛」没有叫「首里城」的备选');
  assert.equal(await refused({ plan: '古宇利岛', action: 'swap_alternative', alternative: '美ら海水族馆' }, [backup('美ら海水族馆', '古宇利岛2027-01-11', { deletedAt: '2026-10-01 00:00:00.000' })]),
    '「古宇利岛」没有叫「美ら海水族馆」的备选');
});
