import assert from 'node:assert/strict';
import test from 'node:test';
import { scriptDrafts } from '../src/modes/code/scriptDraft.ts';

const scriptDraft = (partial: unknown) => scriptDrafts(partial)[0] ?? null;

const script = `const payer = 'Innei';
const total = rows.reduce((s, r) => s + toCents(r.amount), 0);
// split three ways
await tools.propose_expense({
  merchant: '居酒屋',
  amount: fromCents(Math.round(total / 3)),
  currency: \`JPY\`,
  payer,
  consumers: ['Innei', 'Akira', 'Mei'],
  note: \`for \${payer}\`,
});`;
const at = (text: string) => scriptDraft({ code: script.slice(0, script.indexOf(text) + text.length) });

test('nothing is drawn until the script calls a proposal function', () => {
  assert.deepEqual(scriptDrafts({ code: 'const rows = tools.read_expenses({});' }), []);
  assert.deepEqual(scriptDrafts({ code: script.slice(0, 40) }), []);
  assert.deepEqual(scriptDrafts({}), []);
  assert.deepEqual(scriptDrafts(null), []);
});

test('literal fields are read from a half-written call; computed ones are left for the call itself', () => {
  assert.deepEqual(at("merchant: '居酒"), { name: 'propose_expense', arguments: { merchant: '居酒' } });
  assert.deepEqual(at('Math.round(total / 3)),'), { name: 'propose_expense', arguments: { merchant: '居酒屋' } });
  assert.deepEqual(at('payer,'), { name: 'propose_expense', arguments: { merchant: '居酒屋', currency: 'JPY', payer: 'Innei' } });
  assert.deepEqual(scriptDraft({ code: script })?.arguments, {
    merchant: '居酒屋', currency: 'JPY', payer: 'Innei', consumers: ['Innei', 'Akira', 'Mei'],
  });
});

test('an array still being written keeps the items written so far', () => {
  assert.deepEqual(at("'Akira', 'M")?.arguments, { merchant: '居酒屋', currency: 'JPY', payer: 'Innei', consumers: ['Innei', 'Akira', 'M'] });
});

test('a script with several proposals draws each in the order it is written, the next one while it is still being written', () => {
  const code = `tools.propose_expense({ merchant: 'Lunch', amount: '30', currency: 'CNY', payer: 'Alice' });
tools.propose_repayment({ from: 'Bob', to: 'Alice', amou`;
  assert.deepEqual(scriptDrafts({ code }), [
    { name: 'propose_expense', arguments: { merchant: 'Lunch', amount: '30', currency: 'CNY', payer: 'Alice' } },
    { name: 'propose_repayment', arguments: { from: 'Bob', to: 'Alice' } },
  ]);
});

test('calls batched in Promise.all are drawn in the order they are written', () => {
  const code = `const r = await Promise.all([
  tools.propose_expense({ amount: "18.00", currency: "CNY", merchant: "早餐" }),
  tools.propose_expense({ amount: "42.00", currency: "CNY", merchant: "午饭" }),
  tools.propose_expense({ amount: "25.00", currency: "CNY", merch`;
  assert.deepEqual(scriptDrafts({ code }).map(call => (call.arguments as { merchant?: string }).merchant), ['早餐', '午饭', undefined]);
});

test('a call whose argument is not written out keeps its place, so the cards after it line up with the calls that create them', () => {
  const code = `tools.propose_expense(bill);
tools.propose_expense({ merchant: 'Taxi', amount: '12' });`;
  assert.deepEqual(scriptDrafts({ code }), [
    { name: 'propose_expense', arguments: {} },
    { name: 'propose_expense', arguments: { merchant: 'Taxi', amount: '12' } },
  ]);
});

test('a variable that is reassigned is not trusted as a literal', () => {
  assert.deepEqual(scriptDraft({ code: `let who = 'Alice'; who = pick(); tools.propose_expense({ payer: who, merchant: 'Taxi' })` })?.arguments,
    { merchant: 'Taxi' });
});

test('a show_card call is drawn too, with the source written so far', () => {
  const code = 'const rows = tools.read_expenses({});\ntools.show_card({ title: "Trip battery", source: `export default function Body({ data }) {\n  return (<Section title="Footprint"><Setting id="footprint.trip';
  const [draft] = scriptDrafts({ code });
  assert.equal(draft.name, 'show_card');
  assert.equal((draft.arguments as { title: string }).title, 'Trip battery');
  assert.match((draft.arguments as { source: string }).source, /<Setting id="footprint\.trip$/);
});
