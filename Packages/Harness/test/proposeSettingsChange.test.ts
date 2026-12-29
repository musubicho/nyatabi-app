import assert from 'node:assert/strict';
import { test } from 'node:test';

import { cardSummary } from '../src/ledger/context.ts';
import { chatFunctions } from '../src/scenes/index.ts';
import { proposeSettingsChangeTool } from '../src/tools/proposeSettingsChange.ts';
import { ProposalFailure } from '../src/tools/support/parse.ts';
import type { CardContext } from '../src/tools/support/sceneTool.ts';

const current = {
  'widget.showAmounts.lock': true,
  'liveActivity.reminderMinutes': 15,
  'footprint.everyday': 'off',
  'ledger.settlementCurrency': 'CNY',
  'ledger.name': '大阪',
  'profile.displayName': null,
};

const propose = async (changes: unknown, scope: 'home' | 'ledger' = 'home') => {
  const context = { scope, ledgerId: scope === 'ledger' ? 'L1' : null, reader: { appSettings: async () => current } } as unknown as CardContext;
  try {
    return await proposeSettingsChangeTool.card!({ changes }, context);
  } catch (error) {
    if (error instanceof ProposalFailure) return { error: error.message };
    throw error;
  }
};
const error = async (changes: unknown, scope: 'home' | 'ledger' = 'home') => ((await propose(changes, scope)) as { error?: string }).error ?? '';

test('a change card carries several settings, values written as the app stores them', async () => {
  assert.deepEqual(await propose([{ id: 'widget.showAmounts.lock', value: 'false' }, { id: 'liveActivity.reminderMinutes', value: '30' }]),
    { kind: 'settingsChange', targetLedgerId: null });
  assert.deepEqual(await propose([{ id: 'ledger.settlementCurrency', value: 'jpy' }, { id: 'ledger.dates', value: '2026-09-01..2026-09-05' }], 'ledger'),
    { kind: 'settingsChange', targetLedgerId: null });
  assert.deepEqual(await propose([{ id: 'profile.displayName', value: 'Innei' }]), { kind: 'settingsChange', targetLedgerId: null });
});

test('settings the assistant may only open are refused toward a card that opens their screen', async () => {
  assert.match(await error([{ id: 'account.cloudSync', value: 'false' }]), /<OpenScreen screen="settings\.privacy" \/>/);
  assert.match(await error([{ id: 'ledger.locked', value: 'true' }], 'ledger'), /<OpenScreen screen="ledger\.settings" \/>/);
});

test('ledger settings change only from that ledger\'s chat', async () => {
  assert.match(await error([{ id: 'ledger.name', value: '京都' }]), /ledger chat/);
});

test('values outside the setting\'s type or list are refused with what it takes', async () => {
  assert.match(await error([{ id: 'nope.setting', value: 'true' }]), /Unknown setting/);
  assert.match(await error([{ id: 'widget.showAmounts.lock', value: 'off' }]), /true or false/);
  assert.match(await error([{ id: 'liveActivity.reminderMinutes', value: '20' }]), /10, 15, 30/);
  assert.match(await error([{ id: 'footprint.everyday', value: 'max' }]), /off, saver, fine/);
  assert.match(await error([{ id: 'ledger.settlementCurrency', value: 'JP' }], 'ledger'), /currency/);
  assert.match(await error([{ id: 'ledger.dates', value: '2026-09-05..2026-09-01' }], 'ledger'), /dates/);
  assert.match(await error([{ id: 'ledger.dates', value: 'next week' }], 'ledger'), /dates/);
  assert.match(await error([{ id: 'ledger.name', value: '  ' }], 'ledger'), /name/);
  assert.match(await error([{ id: 'ledger.cover', value: 'rocket' }], 'ledger'), /fuji/);
});

test('a card changes something: no empty card, no repeated id, no value it already has', async () => {
  assert.match(await error([]), /at least one/);
  assert.match(await error([{ id: 'widget.showAmounts.lock', value: 'false' }, { id: 'widget.showAmounts.lock', value: 'true' }]), /once/);
  assert.match(await error([{ id: 'widget.showAmounts.lock', value: 'true' }]), /already/);
  assert.match(await error([{ id: 'ledger.settlementCurrency', value: 'cny' }], 'ledger'), /already/);
});

for (const kind of ['home', 'ledger', 'trip'] as const) {
  test(`the ${kind} chat can propose setting changes`, () => {
    assert.ok(chatFunctions(kind).some(tool => tool.definition.name === 'propose_settings_change'));
  });
}

test('<cards> says which settings a card changes', () => {
  assert.equal(cardSummary('settingsChange', JSON.stringify({ changes: [{ id: 'widget.showAmounts.lock', value: 'false' }, { id: 'liveActivity.reminderMinutes', value: '30' }] })),
    'widget.showAmounts.lock=false, liveActivity.reminderMinutes=30');
});
