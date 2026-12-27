import assert from 'node:assert/strict';
import test from 'node:test';
import { scriptDraft } from '../src/modes/code/scriptDraft.ts';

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
  assert.equal(scriptDraft({ code: 'const rows = tools.read_expenses({});' }), null);
  assert.equal(scriptDraft({ code: script.slice(0, 40) }), null);
  assert.equal(scriptDraft({}), null);
  assert.equal(scriptDraft(null), null);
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

test('a script with several proposals draws the first, the card it will create first, while the next one is written', () => {
  const code = `tools.propose_expense({ merchant: 'Lunch', amount: '30', currency: 'CNY', payer: 'Alice' });
tools.propose_repayment({ from: 'Bob', to: 'Alice', amou`;
  assert.deepEqual(scriptDraft({ code }), { name: 'propose_expense', arguments: { merchant: 'Lunch', amount: '30', currency: 'CNY', payer: 'Alice' } });
});

test('a variable that is reassigned is not trusted as a literal', () => {
  assert.deepEqual(scriptDraft({ code: `let who = 'Alice'; who = pick(); tools.propose_expense({ payer: who, merchant: 'Taxi' })` })?.arguments,
    { merchant: 'Taxi' });
});
