import assert from 'node:assert/strict';
import { test } from 'node:test';

import { ledgerMiddleware } from '../src/context/middlewares.ts';
import type { Contribution, LedgerFacts, LedgerReader, Row } from '../src/ports.ts';
import { plansText, tripPhase } from '../src/ledger/trip.ts';

const tokyo = (iso: string) => Date.parse(`${iso}+09:00`);
const ledger: Row = {
  id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo',
};
const plan = (fields: Row): Row => ({
  id: String(fields.title), ledgerId: 'L1', kind: 'sight', placeId: null, endPlaceId: null, startDate: null, startTime: null, endDate: null,
  endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null,
  createdAt: '2026-09-30 00:00:00.000', ...fields,
});
const plans = [
  plan({ kind: 'lodging', title: '那霸住宿', startDate: '2027-01-08', endDate: '2027-01-10' }),
  plan({ title: '浅草寺', startDate: '2027-01-09', note: '早上人少', canceledAt: '2026-10-01 00:00:00.000' }),
  plan({ title: '美ら海水族馆', startDate: '2027-01-10', startTime: '13:00', placeId: 'P9', note: '最后入馆 17:30' }),
  plan({ title: '古宇利岛', note: '开车过跨海大桥' }),
];
const facts = (list: Row[] = plans): LedgerFacts => ({
  ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }], members: [{ participantId: 'U1', actorId: 'A1' }],
  places: [{ id: 'P9', name: '美ら海水族館', deletedAt: null }], expenses: [], transfers: [], plans: list,
});
const env = (now: number) => ({ now, locale: 'en-US', timeZone: 'Asia/Shanghai', actorId: 'A1' });

test('the trip phase follows the trip time zone, not the phone', () => {
  assert.deepEqual(tripPhase(ledger, tokyo('2026-09-30T12:00:00'), 'Asia/Shanghai'), { kind: 'before', daysLeft: 100 });
  assert.deepEqual(tripPhase(ledger, Date.parse('2027-01-07T15:30:00Z'), 'Asia/Shanghai'), { kind: 'during', day: 1, total: 5 });
  assert.deepEqual(tripPhase(ledger, tokyo('2027-01-10T09:00:00'), 'Asia/Shanghai'), { kind: 'during', day: 3, total: 5 });
  assert.deepEqual(tripPhase(ledger, tokyo('2027-01-13T09:00:00'), 'Asia/Shanghai'), { kind: 'after' });
  assert.equal(tripPhase({ ...ledger, startsOn: null, endsOn: null }, tokyo('2027-01-10T09:00:00'), 'Asia/Shanghai'), null);
});

test('before the trip every plan is listed in full, ideas last', () => {
  assert.equal(plansText(facts(), env(tokyo('2026-09-30T12:00:00'))), [
    '行程：',
    '- 1/8–1/10 那霸住宿（住宿 · 未订）',
    '- 1/9 周六 浅草寺（游玩；早上人少）[已取消]',
    '- 1/10 周日 13:00 美ら海水族馆（游玩 · 美ら海水族館；最后入馆 17:30）',
    '- 想去：古宇利岛（游玩；开车过跨海大桥）',
  ].join('\n'));
});

test('during the trip only today and tomorrow keep their notes', () => {
  assert.equal(plansText(facts(), env(tokyo('2027-01-10T09:00:00'))), [
    '行程：',
    '- 1/8–1/10 那霸住宿（住宿 · 未订）',
    '- 1/9 周六 浅草寺（游玩）[已取消]',
    '- 1/10 周日 13:00 美ら海水族馆（游玩 · 美ら海水族館；最后入馆 17:30）',
    '- 想去：古宇利岛',
  ].join('\n'));
});

test('after the trip plans collapse to per-day counts', () => {
  assert.equal(plansText(facts(), env(tokyo('2027-01-13T09:00:00'))), [
    '行程：',
    '- 1/8 周五：1 项',
    '- 1/10 周日：1 项',
    '- 想去：1 项',
  ].join('\n'));
});

test('a ledger without dates has no plans section', () => {
  assert.equal(plansText({ ...facts(), ledger: { ...ledger, startsOn: null, endsOn: null } }, env(tokyo('2026-09-30T12:00:00'))), null);
});

test('a long itinerary collapses the days furthest from today and caps ideas', () => {
  const many = [
    ...['08', '09', '10', '11', '12'].flatMap(day => Array.from({ length: 40 }, (_, i) =>
      plan({ title: `景点 ${day}-${i}`, startDate: `2027-01-${day}`, startTime: `${String(8 + (i % 12)).padStart(2, '0')}:00` }))),
    ...Array.from({ length: 30 }, (_, i) => plan({ title: `想去 ${i}` })),
  ];
  const lines = plansText(facts(many), env(tokyo('2027-01-08T09:00:00')))!.split('\n');
  assert.ok(lines.length <= 81, `${lines.length} lines`);
  assert.ok(lines.join('\n').length <= 4000);
  assert.ok(lines.includes('- 1/12 周二：40 项'));
  assert.ok(lines.includes('- 1/8 周五 08:00 景点 08-0（游玩）'));
  assert.equal(lines.filter(line => line.startsWith('- 想去：')).length, 20);
  assert.equal(lines.at(-1), '- 还有 10 项想去');
});

function reader(list: () => Row[]): LedgerReader {
  return {
    ledgerFacts: async () => facts(list()),
    activeLedgers: async () => [], ledger: async () => ledger, profile: async () => null,
    conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
    pendingReceiptIds: async () => [], receipt: async () => null, referenceMessages: async () => [], proposalCards: async () => [],
  };
}

test('the ledger state resends only the section that changed', async () => {
  let current = plans;
  const middleware = () => ledgerMiddleware(reader(() => current), env(tokyo('2026-09-30T12:00:00')), { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, 'R1');
  const assembly = (previous: Contribution[], isNewSession: boolean) => ({
    sessionId: 'S1', isNewSession, isAfterTools: false, conversationId: 'C1', userMessageId: 'M1', previousContributions: previous,
  });
  const first = await middleware().collect(assembly([], true));
  assert.deepEqual(first.map(c => c.source), ['ledger-state:overview', 'ledger-state:money', 'ledger-state:plans']);
  assert.ok(first.every(c => c.placement === 'sessionStart'));
  const overview = (first[0].content[0] as { text: string }).text;
  assert.match(overview, /行程时区：Asia\/Tokyo/);
  assert.doesNotMatch((first[1].content[0] as { text: string }).text, /最近消费/);

  assert.deepEqual(await middleware().collect(assembly(first, false)), []);

  current = [...plans, plan({ title: '备濑福木林道' })];
  const second = await middleware().collect(assembly(first, false));
  assert.deepEqual(second.map(c => c.source), ['ledger-state:plans']);
  assert.equal(second[0].placement, 'beforeCurrentUserMessage');
  assert.match((second[0].content[0] as { text: string }).text, /想去：备濑福木林道/);
});
