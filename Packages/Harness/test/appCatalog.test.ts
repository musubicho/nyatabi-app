import assert from 'node:assert/strict';
import { test } from 'node:test';

import { appGuide, catalog, catalogIndex } from '../src/app/catalog.ts';
import { chatFunctions, chatSystemPrompt } from '../src/scenes/index.ts';
import { openScreenTool } from '../src/tools/openScreen.ts';
import type { CardContext } from '../src/tools/support/sceneTool.ts';
import { ProposalFailure } from '../src/tools/support/parse.ts';

const cardContext = (scope: 'home' | 'ledger') => ({ scope, ledgerId: scope === 'ledger' ? 'L1' : null } as CardContext);
const openScreen = async (args: unknown, scope: 'home' | 'ledger' = 'home') => {
  try {
    return await openScreenTool.card!(args, cardContext(scope));
  } catch (error) {
    if (error instanceof ProposalFailure) return { error: error.message };
    throw error;
  }
};

test('open_screen makes an open card for a catalog screen', async () => {
  assert.deepEqual(await openScreen({ screen: 'settings.widgets' }), { kind: 'openScreen', targetLedgerId: null });
  assert.deepEqual(await openScreen({ screen: 'ledger.settings' }, 'ledger'), { kind: 'openScreen', targetLedgerId: null });
});

test('open_screen refuses screens the catalog lacks and ledger screens outside a ledger', async () => {
  assert.match((await openScreen({ screen: 'settings.teleport' }) as { error: string }).error, /Unknown screen/);
  assert.match((await openScreen({ screen: 'ledger.settings' }, 'home') as { error: string }).error, /ledger chat/);
});

for (const kind of ['home', 'ledger', 'trip'] as const) {
  test(`the ${kind} chat can open screens`, () => {
    assert.ok(chatFunctions(kind).some(tool => tool.definition.name === 'open_screen'));
  });
}

test('every setting opens on a screen the catalog lists', () => {
  const screens = new Set(catalog.screens.map(screen => screen.id));
  assert.deepEqual(catalog.settings.filter(setting => !screens.has(setting.screen)).map(setting => setting.id), []);
});

test('ids are unique across screens, settings and actions', () => {
  const ids = [...catalog.screens, ...catalog.settings, ...catalog.actions].map(entry => entry.id);
  const seen = new Set<string>();
  assert.deepEqual(ids.filter(id => seen.has(id) || !seen.add(id)), []);
});

// The index writes settings as group.{key[marks], ...}; expand it back to ids.
function indexedSettings(): Map<string, string> {
  const ids = new Map<string, string>();
  for (const match of catalogIndex().matchAll(/^([\w]+)\.\{(.*)\}$/gm)) {
    for (const key of match[2].split(', ')) {
      const [, name, marks = ''] = /^([\w.]+)(?:\[(\w+)\])?$/.exec(key)!;
      ids.set(`${match[1]}.${name}`, marks);
    }
  }
  return ids;
}

test('the index names every setting once, and every screen and action', () => {
  assert.deepEqual([...indexedSettings().keys()].sort(), catalog.settings.map(setting => setting.id).sort());
  const index = catalogIndex();
  for (const { id } of [...catalog.screens, ...catalog.actions]) assert.match(index, new RegExp(`[ :]${id.replace('.', '\\.')}(,|\\n)`), id);
});

test('the index marks ledger, Pro and open-only settings', () => {
  const marks = indexedSettings();
  assert.equal(marks.get('account.cloudSync'), 'N');
  assert.equal(marks.get('widget.showAmounts.lock'), '');
  assert.equal(marks.get('weatherReminders.enabled'), 'P');
  assert.equal(marks.get('ledger.trackDetail'), 'LP');
  assert.equal(marks.get('ledger.locked'), 'LN');
});

test('Pro-only values are values of their setting, and mark it Pro', () => {
  const withProValues = catalog.settings.filter(setting => setting.proValues);
  assert.ok(withProValues.length);
  for (const setting of withProValues) {
    assert.ok(Array.isArray(setting.values) && setting.proValues!.every(value => (setting.values as unknown[]).includes(value)), setting.id);
    assert.equal(indexedSettings().get(setting.id), 'P', setting.id);
  }
});

test('every enum setting lists its values, so the assistant can only pick real ones', () => {
  assert.deepEqual(catalog.settings.filter(setting => setting.type === 'enum' && !Array.isArray(setting.values)).map(setting => setting.id), []);
});

test('app_guide by setting id gives its values, default and screen path', () => {
  const guide = appGuide('liveActivity.reminderMinutes');
  assert.ok(!('error' in guide));
  assert.deepEqual(guide.settings.map(s => s.id), ['liveActivity.reminderMinutes']);
  assert.deepEqual(guide.settings[0].values, [10, 15, 30]);
  assert.equal(guide.settings[0].default, 15);
  assert.equal(guide.settings[0].path, 'Settings › Live Activities');
});

test('app_guide by screen id gives the screen and every setting on it', () => {
  const guide = appGuide('settings.widgets');
  assert.ok(!('error' in guide));
  assert.deepEqual(guide.screens.map(s => s.id), ['settings.widgets']);
  assert.deepEqual(guide.settings.map(s => s.id), ['widget.showAmounts.home', 'widget.showAmounts.lock']);
});

test('app_guide by group prefix gives every setting in the group', () => {
  const guide = appGuide('footprint');
  assert.ok(!('error' in guide));
  assert.ok(guide.settings.length >= 5);
  assert.ok(guide.settings.every(s => s.id.startsWith('footprint.')));
});

for (const kind of ['home', 'ledger', 'trip'] as const) {
  test(`the ${kind} chat carries the catalog and can call app_guide`, () => {
    assert.ok(chatSystemPrompt(kind).includes(catalogIndex()));
    assert.ok(chatFunctions(kind).some(tool => tool.definition.name === 'app_guide'));
    assert.ok(chatFunctions(kind, true, true).some(tool => tool.definition.name === 'app_guide'), 'read-only chats can still look things up');
  });
}

test('app_guide for an unknown topic lists the topics it knows', () => {
  const guide = appGuide('teleport');
  assert.ok('error' in guide);
  assert.match(guide.error, /footprint/);
  assert.match(guide.error, /liveActivity/);
});

test('an open card tells the model it was shown, and is not listed with the proposal cards', async () => {
  const { MemoryStore } = await import('./support/memoryStore.ts');
  const store = new MemoryStore('C1');
  store.begin('R1', 'where are widget settings');
  await store.checkpoint('C1', 'R1', 'A1', JSON.stringify({ role: 'assistant', stopReason: 'toolUse', timestamp: 1,
    content: [{ type: 'toolCall', id: 'T1', name: 'open_screen', arguments: { screen: 'settings.widgets' } }] }));
  const shown = await store.commitToolExecution({ conversationId: 'C1', runId: 'R1', assistantMessageId: 'A1', toolCallId: 'T1', name: 'open_screen',
    arguments: '{"screen":"settings.widgets"}', outcome: { kind: 'openScreen', targetLedgerId: null } });
  assert.match(shown.resultJSON, /\\"status\\":\\"awaiting_tap\\"/);
  assert.deepEqual(store.cards, []);
});

test('a completed ledger still opens screens, since opening one changes no records', async () => {
  const { validateCard } = await import('../src/tools/support/card.ts');
  const archived = { id: 'L1', name: 'Kyoto', archivedAt: '2026-12-01 00:00:00.000' };
  const reader = { conversation: async (id: string) => ({ id, scope: 'ledger', ledgerId: 'L1' }), ledger: async () => archived };
  const context = { reader, env: { now: 0, locale: 'en-US', timeZone: 'Asia/Tokyo', actorId: 'A1' }, conversationId: 'C1' } as never;
  assert.deepEqual(await validateCard(openScreenTool, { screen: 'ledger.export' }, context), { kind: 'openScreen', targetLedgerId: null });
  for (const kind of ['ledger', 'trip'] as const) {
    assert.ok(chatFunctions(kind, true, true).some(tool => tool.definition.name === 'open_screen'), `${kind} read-only chats offer open_screen`);
  }
});
