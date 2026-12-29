import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { LedgerReader } from '../src/ports.ts';
import { chatFunctions } from '../src/scenes/index.ts';
import { ledgerSchema } from '../src/tools/support/ledgerSchema.ts';
import { validateTool } from './support/validateTool.ts';

const reader: LedgerReader = {
  ledgerFacts: async () => null, activeLedgers: async () => [], ledger: async () => null, profile: async () => ({ displayName: '小明' }),
  conversation: async id => ({ id, scope: 'home', ledgerId: null, referenceConversationId: null, referenceUntil: null }),
  chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
};
const env = { now: Date.parse('2026-09-30T12:00:00+08:00'), locale: 'en-US', timeZone: 'Asia/Shanghai', actorId: 'A1' };
const trip = (extra: Record<string, unknown> = {}) => ({
  name: '冲绳 2027', members: ['小周'], currency: 'JPY', startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo',
  stays: [{ area: '那霸', checkIn: '2027-01-08', checkOut: '2027-01-10' }, { area: '恩纳', checkIn: '2027-01-10', checkOut: '2027-01-12' }],
  ...extra,
});
const propose = (args: unknown) => validateTool('propose_ledger', args, { reader, env, conversationId: 'C1' });

test('the new-ledger card takes a time zone and stays, the ledger form does not', () => {
  const tool = chatFunctions('home').find(t => t.definition.name === 'propose_ledger')!.definition;
  const properties = (tool.parameters as { properties: Record<string, unknown> }).properties;
  assert.ok('timeZone' in properties && 'stays' in properties);
  assert.ok(!('stays' in ledgerSchema.properties) && !('timeZone' in ledgerSchema.properties));
});

test('a trip with a time zone and back-to-back stays is a valid card', async () => {
  assert.deepEqual(await propose(trip()), { kind: 'ledgerProposal', targetLedgerId: null });
});

test('the time zone must be a real IANA zone', async () => {
  assert.deepEqual(await propose(trip({ timeZone: 'Mars/Base' })), { error: '时区无效：Mars/Base' });
});

test('stays need trip dates, an area, a checkout after check-in, the trip range and no overlap', async () => {
  assert.deepEqual(await propose(trip({ startsOn: undefined, endsOn: undefined })), { error: '住宿分段需要先定开始和结束日期' });
  assert.deepEqual(await propose(trip({ stays: [{ area: ' ', checkIn: '2027-01-08', checkOut: '2027-01-10' }] })), { error: '住宿分段要写住在哪一片' });
  assert.deepEqual(await propose(trip({ stays: [{ area: '那霸', checkIn: '2027-01-10', checkOut: '2027-01-10' }] })), { error: '「那霸」退房要晚于入住' });
  assert.deepEqual(await propose(trip({ stays: [{ area: '恩纳', checkIn: '2027-01-10', checkOut: '2027-01-13' }] })), { error: '「恩纳」不在行程日期 2027-01-08 至 2027-01-12 之内' });
  assert.deepEqual(await propose(trip({ stays: [{ area: '那霸', checkIn: '2027-01-08', checkOut: '2027-01-11' }, { area: '恩纳', checkIn: '2027-01-10', checkOut: '2027-01-12' }] })),
    { error: '「恩纳」和「那霸」的日期重叠了' });
});

test('the home chat records an expense into the ledger it names, without plan links', async () => {
  assert.deepEqual(chatFunctions('home').map(t => t.definition.name), ['get_current_location', 'search_nearby_places', 'ask_place', 'ask_date', 'propose_ledger', 'propose_expense', 'search_chat_history', 'read_chat_history', 'app_guide', 'propose_settings_change', 'show_card', 'propose_action', 'propose_import', 'run', 'read_file', 'feedback']);
  const expense = chatFunctions('home').find(t => t.definition.name === 'propose_expense')!.definition;
  const parameters = expense.parameters as { required: string[]; properties: Record<string, unknown> };
  assert.ok(parameters.required.includes('ledger') && 'ledger' in parameters.properties);
  assert.ok(!('plan' in parameters.properties));
  const ledgerExpense = chatFunctions('ledger').find(t => t.definition.name === 'propose_expense')!.definition;
  assert.ok(!('ledger' in (ledgerExpense.parameters as { properties: Record<string, unknown> }).properties), 'a ledger chat records into itself');
  const { homeText } = await import('../src/ledger/context.ts');
  const text = await homeText(reader, env);
  assert.doesNotMatch(text, /propose_expense|默认记到/);
});
