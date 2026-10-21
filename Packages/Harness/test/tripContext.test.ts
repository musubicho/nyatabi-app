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
    '<plans timezone="Asia/Tokyo">',
    '- 1/8–1/10 那霸住宿 (lodging · not booked)',
    '- 1/9 Sat 浅草寺 (sight; 早上人少) [canceled]',
    '- 1/10 Sun 13:00 美ら海水族馆 (sight · 美ら海水族館; 最后入馆 17:30)',
    '- Idea: 古宇利岛 (sight; 开车过跨海大桥)',
    '</plans>',
  ].join('\n'));
});

test('during the trip only today and tomorrow keep their notes', () => {
  assert.equal(plansText(facts(), env(tokyo('2027-01-10T09:00:00'))), [
    '<plans timezone="Asia/Tokyo">',
    '- 1/8–1/10 那霸住宿 (lodging · not booked)',
    '- 1/9 Sat 浅草寺 (sight) [canceled]',
    '- 1/10 Sun 13:00 美ら海水族馆 (sight · 美ら海水族館; 最后入馆 17:30)',
    '- Idea: 古宇利岛',
    '</plans>',
  ].join('\n'));
});

test('after the trip plans collapse to per-day counts', () => {
  assert.equal(plansText(facts(), env(tokyo('2027-01-13T09:00:00'))), [
    '<plans timezone="Asia/Tokyo">',
    '- 1/8 Fri: 1 plans',
    '- 1/10 Sun: 1 plans',
    '- Ideas: 1',
    '</plans>',
  ].join('\n'));
});

test('backups are listed under their plan, swapped ones with the reason', () => {
  const alternatives: Row[] = [
    { id: 'A1', planId: '美ら海水族馆', title: '国际通', startTime: '13:00', endTime: '17:00', kind: 'sight', note: '下雨时', swapReason: null, deletedAt: null, sortIndex: 0 },
    { id: 'A2', planId: '美ら海水族馆', title: '古宇利岛', startTime: '13:00', endTime: null, kind: 'sight', note: null, swapReason: 'rain', deletedAt: null, sortIndex: 1 },
    { id: 'A3', planId: '美ら海水族馆', title: '已删', kind: 'sight', note: null, swapReason: null, deletedAt: '2026-10-01 00:00:00.000', sortIndex: 2 },
  ];
  assert.equal(plansText({ ...facts(), alternatives }, env(tokyo('2027-01-10T09:00:00'))), [
    '<plans timezone="Asia/Tokyo">',
    '- 1/8–1/10 那霸住宿 (lodging · not booked)',
    '- 1/9 Sat 浅草寺 (sight) [canceled]',
    '- 1/10 Sun 13:00 美ら海水族馆 (sight · 美ら海水族館; 最后入馆 17:30)',
    '  - Backup: 国际通 13:00–17:00 (sight; 下雨时)',
    '  - Backup: 古宇利岛 13:00 (sight) [swapped out: rain]',
    '- Idea: 古宇利岛',
    '</plans>',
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
  const lines = plansText(facts(many), env(tokyo('2027-01-08T09:00:00')))!.split('\n').slice(1, -1);
  assert.ok(lines.length <= 80, `${lines.length} lines`);
  assert.ok(lines.join('\n').length <= 4000);
  assert.ok(lines.includes('- 1/12 Tue: 40 plans'));
  assert.ok(lines.includes('- 1/8 Fri 08:00 景点 08-0 (sight)'));
  assert.equal(lines.filter(line => line.startsWith('- Idea: ')).length, 20);
  assert.equal(lines.at(-1), '- 10 more ideas');
});

function reader(list: () => Row[]): LedgerReader {
  return {
    ledgerFacts: async () => facts(list()),
    activeLedgers: async () => [], ledger: async () => ledger, profile: async () => null,
    conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
    chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
  };
}

test('the ledger state resends only the section that changed', async () => {
  let current = plans;
  const middleware = () => ledgerMiddleware(reader(() => current), env(tokyo('2026-09-30T12:00:00')), { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, 'R1');
  const assembly = (previous: Contribution[], isNewSession: boolean) => ({
    sessionId: 'S1', isNewSession, isAfterTools: false, conversationId: 'C1', userMessageId: 'M1', previousContributions: previous, history: [],
  });
  const first = await middleware().collect(assembly([], true));
  assert.deepEqual(first.map(c => c.source), ['ledger-state:overview', 'ledger-state:balances', 'ledger-state:plans']);
  assert.ok(first.every(c => c.placement === 'sessionStart'));
  const overview = (first[0].content[0] as { text: string }).text;
  assert.match(overview, /timezone="Asia\/Tokyo"/);
  assert.doesNotMatch((first[1].content[0] as { text: string }).text, /<expenses/);

  assert.deepEqual(await middleware().collect(assembly(first, false)), []);

  current = [...plans, plan({ title: '备濑福木林道' })];
  const second = await middleware().collect(assembly(first, false));
  assert.deepEqual(second.map(c => c.source), ['ledger-state:plans']);
  assert.equal(second[0].placement, 'beforeCurrentUserMessage');
  assert.match((second[0].content[0] as { text: string }).text, /<added>\n- Idea: 备濑福木林道/);
});

test('a trip lists lodging only in plans: paid stays show as booked, unattached lodging expenses get their own line', async () => {
  const spend = (id: string, merchant: string, planId: string | null, occurredAt: string, endsAt: string | null) => ({
    expense: { id, merchant, currency: 'JPY', category: 'lodging', occurredAt, endsAt, timeZone: 'Asia/Tokyo', placeId: null, planId, deletedAt: null },
    lines: [{ id: `${id}L`, kind: 'item', splitRule: 'weighted', amountMinor: '32000', sortOrder: '0' }],
    consumers: [{ lineId: `${id}L`, participantId: 'U1', weight: '1', exactMinor: null }], payments: [{ participantId: 'U1', amountMinor: '32000' }],
  });
  const withStays: LedgerFacts = {
    ...facts(),
    expenses: [spend('E1', 'Hotel Collective', '那霸住宿', '2027-01-08 06:00:00.000', null),
      spend('E2', 'Hotel Moon', null, '2027-01-10 06:00:00.000', '2027-01-12 02:00:00.000')],
  };
  const text = plansText(withStays, env(tokyo('2026-09-30T12:00:00')))!;
  assert.match(text, /- 1\/8–1\/10 那霸住宿 \(lodging · booked: Hotel Collective 32000 JPY\)/);
  assert.match(text, /- Paid lodging: Hotel Moon 1\/10–1\/12\n<\/plans>$/);
  const sections = await ledgerMiddleware({ ...reader(() => plans), ledgerFacts: async () => withStays }, env(tokyo('2026-09-30T12:00:00')),
    { kind: 'ledger', ledgerId: 'L1', defaultTargetId: null }, 'R1').collect({
    sessionId: 'S1', isNewSession: true, isAfterTools: false, conversationId: 'C1', userMessageId: 'M1', previousContributions: [], history: [],
  });
  assert.ok(!sections.some(c => c.source === 'ledger-state:lodging'));
});
