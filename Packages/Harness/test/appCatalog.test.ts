import assert from 'node:assert/strict';
import { test } from 'node:test';

import { appGuide, catalog, catalogIndex } from '../src/app/catalog.ts';

test('every setting opens on a screen the catalog lists', () => {
  const screens = new Set(catalog.screens.map(screen => screen.id));
  assert.deepEqual(catalog.settings.filter(setting => !screens.has(setting.screen)).map(setting => setting.id), []);
});

test('ids are unique across screens, settings and actions', () => {
  const ids = [...catalog.screens, ...catalog.settings, ...catalog.actions].map(entry => entry.id);
  const seen = new Set<string>();
  assert.deepEqual(ids.filter(id => seen.has(id) || !seen.add(id)), []);
});

test('the index names every screen, setting and action once', () => {
  const index = catalogIndex();
  for (const { id } of [...catalog.screens, ...catalog.settings, ...catalog.actions]) {
    assert.equal(index.split('\n').filter(line => line.startsWith(`${id}:`) || line.startsWith(`${id} `)).length, 1, id);
  }
});

test('the index marks settings the assistant can only open, and Pro and ledger ones', () => {
  const line = (id: string) => catalogIndex().split('\n').find(text => text.startsWith(`${id} `) || text.startsWith(`${id}:`))!;
  assert.match(line('account.cloudSync'), /open only/);
  assert.doesNotMatch(line('widget.showAmounts.lock'), /open only/);
  assert.match(line('weatherReminders.enabled'), /Pro/);
  assert.match(line('ledger.timeZone'), /ledger/);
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

test('app_guide for an unknown topic lists the topics it knows', () => {
  const guide = appGuide('teleport');
  assert.ok('error' in guide);
  assert.match(guide.error, /footprint/);
  assert.match(guide.error, /liveActivity/);
});
