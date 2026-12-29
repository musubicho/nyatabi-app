import assert from 'node:assert/strict';
import { test } from 'node:test';

import { appGuide, catalog, catalogIndex } from '../src/app/catalog.ts';
import { chatFunctions, chatSystemPrompt } from '../src/scenes/index.ts';
for (const kind of ['home', 'ledger', 'trip'] as const) {
  test(`the ${kind} chat can open screens with a card`, () => {
    assert.ok(chatFunctions(kind).some(tool => tool.definition.name === 'show_card'));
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

test('a completed ledger still offers cards, so it can send the user to a screen', () => {
  for (const kind of ['ledger', 'trip'] as const) {
    assert.ok(chatFunctions(kind, true, true).some(tool => tool.definition.name === 'show_card'), `${kind} read-only chats offer show_card`);
  }
});
