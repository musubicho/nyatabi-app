import assert from 'node:assert/strict';
import test from 'node:test';
import { cardDeclarations, isNavigationOnly, validateCardTree } from '../src/cards/validate.ts';
import type { CardNode } from '../src/cards/runtime.ts';

let next = 0;
const node = (type: string, props: Record<string, unknown> = {}, children: CardNode[] = [], handlers?: string[]): CardNode =>
  ({ id: `r/${next++}`, type, props, children, ...(handlers ? { handlers } : {}) });
const text = (value: string) => node('#text', { text: value });
const home = { scope: 'home' as const };
const ledger = { scope: 'ledger' as const };

test('a settings card and a display card pass', () => {
  assert.doesNotThrow(() => validateCardTree([
    node('Section', { title: 'Footprint' }, [node('Setting', { id: 'footprint.tripDefault', note: 'Fine uses more battery' }), node('Setting', { id: 'footprint.pauseWhenStill' })]),
    node('Note', {}, [text('Use saver while traveling.')]),
    node('Footer', {}, [node('OpenScreen', { screen: 'settings.footprint' }), node('Submit', { label: 'Done' }, [], ['summary'])]),
  ], home));
  assert.doesNotThrow(() => validateCardTree([
    node('Stats', { items: [{ value: { $node: node('Money', { amount: '4600', currency: 'JPY' }) }, label: 'Today' }, { value: '3', label: 'Spends' }] }),
    node('Chart', { points: [{ x: '1/12', y: 7840 }, { x: '1/13', y: 5920 }], highlight: 1 }),
    node('ExpenseRow', { expense: { id: 'e1', merchant: 'Ichiran', total: { amount: '2980', currency: 'JPY' }, occurred_at: '2027-01-14T12:40:00+09:00', category_id: 'food' } }),
    node('Text', {}, [text('Total '), node('Money', { amount: '4600', currency: 'JPY' })]),
    node('Setting', { id: 'ledger.trackDetail' }),
  ], ledger));
});

test('each broken rule is refused with the node and the prop it is about', () => {
  const refused = (tree: CardNode[], pattern: RegExp, context: { scope: 'home' | 'ledger' } = home) =>
    assert.throws(() => validateCardTree(tree, context), (error: Error) => pattern.test(error.message), pattern.source);
  refused([node('Carousel')], /Unknown component Carousel/);
  refused([node('Row', { label: 'a', colour: 'red' })], /Row .*colour.*label/);
  refused([node('Row', {})], /Row .*needs label/);
  refused([node('Row', { label: 3 })], /Row .*label.*string/);
  refused([node('Row', { label: 'a' }, [], ['onPress'])], /Row .*onPress/);
  refused([node('Setting', { id: 'footprint.nope' })], /footprint\.nope.*not a setting/);
  refused([node('Setting', { id: 'ai.enabled' })], /ai\.enabled.*OpenScreen/);
  refused([node('Setting', { id: 'ledger.name' })], /ledger\.name.*ledger chat/);
  refused([node('OpenScreen', { screen: 'settings.nowhere' })], /settings\.nowhere.*not a screen/);
  refused([node('OpenScreen', { screen: 'ledger.export' })], /ledger\.export.*ledger chat/);
  refused([node('Money', { amount: 12.5, currency: 'JPY' })], /Money .*amount.*decimal string/);
  refused([node('Money', { amount: '12.5', currency: 'yen' })], /Money .*currency/);
  refused([node('Chart', { points: [] })], /Chart .*points/);
  refused([node('Stats', { items: [1, 2] })], /Stats .*items/);
  refused([node('Picker', { name: 'p', options: [{ value: 'a' }] })], /Picker .*options/);
  refused([node('Footer', {}, [node('Submit')]), node('Footer', {}, [node('Submit')])], /one Footer/);
  refused([node('Footer', {}, [node('Text', {}, [text('x')])])], /Footer .*Text/);
  refused([node('Submit')], /Submit .*Footer/);
  refused([node('Section', {}, [node('Footer')])], /Footer .*top level/);
  refused([node('Row', { label: 'a' }, [text('child')])], /Row .*children/);
  refused(Array.from({ length: 201 }, () => node('Row', { label: 'a' })), /200/);
});

test('a card with only one OpenScreen is a navigation card', () => {
  assert.equal(isNavigationOnly([node('OpenScreen', { screen: 'settings.footprint' })]), true);
  assert.equal(isNavigationOnly([node('Footer', {}, [node('OpenScreen', { screen: 'settings.footprint' })])]), true);
  assert.equal(isNavigationOnly([node('Text', {}, [text('x')]), node('OpenScreen', { screen: 'settings.footprint' })]), false);
});

test('the declarations name every component and hook, point at <app_catalog> for ids, and stay short', () => {
  const text = cardDeclarations();
  for (const name of ['Section', 'Row', 'Text', 'Note', 'Setting', 'Toggle', 'Picker', 'Stepper', 'TextField', 'DatePicker', 'Button', 'OpenScreen',
    'Submit', 'Footer', 'Stats', 'Money', 'ExpenseRow', 'Chart', 'useState', 'useMemo', 'useSetting']) assert.match(text, new RegExp(`\\b${name}\\b`), name);
  assert.match(text, /type SettingId = string; \/\/ a setting id from <app_catalog> not marked \[N\]/);
  assert.match(text, /type ScreenId = string; \/\/ a screen id from <app_catalog>/);
  assert.ok(text.length < 3500, `${text.length} characters`);
});

test('a DatePicker may start empty, a Row icon is a card icon, a Stepper value stays in its range, and TextField is one line', () => {
  assert.doesNotThrow(() => validateCardTree([node('DatePicker', { name: 'day', value: null })], ledger));
  assert.throws(() => validateCardTree([node('Row', { label: 'Battery', icon: 'nope' })], ledger), /Row \(r\/\d+\) icon must be one of/);
  assert.doesNotThrow(() => validateCardTree([node('Row', { label: 'Battery', icon: 'battery' })], ledger));
  assert.throws(() => validateCardTree([node('Stepper', { name: 'people', value: 0, min: 1, max: 8 })], ledger), /value 0 is outside 1…8/);
  assert.throws(() => validateCardTree([node('TextField', { name: 'note', multiline: true })], ledger), /has no prop multiline/);
});
