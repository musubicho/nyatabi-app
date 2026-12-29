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

test('ids are unique across screens, settings and operations', () => {
  const ids = [...catalog.screens, ...catalog.settings, ...catalog.operations].map(entry => entry.id);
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

test('the index names every setting once, and every screen', () => {
  assert.deepEqual([...indexedSettings().keys()].sort(), catalog.settings.map(setting => setting.id).sort());
  const index = catalogIndex();
  for (const { id } of catalog.screens) assert.match(index, new RegExp(`[ :]${id.replace('.', '\\.')}(,|\\n)`), id);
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

// The operations line writes ids as group.{key[mark], ...} like settings: D runs at once, C shows a confirm card, N only opens a screen.
function indexedOperations(): Map<string, string> {
  const line = catalogIndex().split('\n').find(row => row.startsWith('operations'))!;
  const ids = new Map<string, string>();
  for (const match of line.matchAll(/(\w+)\.\{([^}]*)\}/g)) {
    for (const key of match[2].split(', ')) {
      const [, name, mark] = /^([\w.]+)\[(\w)\]$/.exec(key)!;
      ids.set(`${match[1]}.${name}`, mark);
    }
  }
  return ids;
}

test('the index names every operation once with its risk mark', () => {
  const marks = indexedOperations();
  assert.deepEqual([...marks.keys()].sort(), catalog.operations.map(op => op.id).sort());
  for (const op of catalog.operations) assert.equal(marks.get(op.id), { direct: 'D', confirm: 'C', 'open-only': 'N' }[op.risk], op.id);
});

test('every operation is well formed for its risk', () => {
  const screens = new Set(catalog.screens.map(screen => screen.id));
  const tools = new Set((['home', 'ledger', 'trip'] as const).flatMap(kind => chatFunctions(kind).map(tool => tool.definition.name)));
  const problems: string[] = [];
  for (const op of catalog.operations) {
    if (!/^[a-z]+(\.[a-zA-Z]+)+$/.test(op.id)) problems.push(`${op.id}: id`);
    if (!['global', 'ledger'].includes(op.scope)) problems.push(`${op.id}: scope`);
    if (!op.summary?.trim()) problems.push(`${op.id}: summary`);
    if (op.screen && !screens.has(op.screen)) problems.push(`${op.id}: screen ${op.screen}`);
    if (op.via && !tools.has(op.via)) problems.push(`${op.id}: via ${op.via}`);
    if (op.args && (op.args.type !== 'object' || typeof op.args.properties !== 'object' || op.args.additionalProperties !== false)) problems.push(`${op.id}: args`);
    if (op.risk === 'direct' && (!op.args || !op.layer || op.via)) problems.push(`${op.id}: direct needs args and a layer, no card tool`);
    if (op.risk === 'confirm' && !(op.via ? !op.args : op.card === 'generic' && op.args && op.layer)) problems.push(`${op.id}: confirm needs a card tool, or the generic card with args and a layer`);
    if (op.risk === 'open-only' && (!(op.screen || op.howTo) || op.args)) problems.push(`${op.id}: open-only needs a screen or howTo, no args`);
  }
  assert.deepEqual(problems, []);
});

test('app_guide by operation id or group gives the operation with its risk and where it is', () => {
  const guide = appGuide('ledger.markDone');
  assert.ok(!('error' in guide));
  assert.deepEqual(guide.operations.map(op => [op.id, op.risk]), [['ledger.markDone', 'direct']]);
  const group = appGuide('expense');
  assert.ok(!('error' in group) && group.operations.some(op => op.id === 'expense.record' && op.risk === 'confirm'));
  const restore = appGuide('backup.restore');
  assert.ok(!('error' in restore) && restore.operations[0].path === 'Settings › iCloud Backup');
});
