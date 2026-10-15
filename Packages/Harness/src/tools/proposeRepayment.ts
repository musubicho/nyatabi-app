import type { ToolDefinition } from './support/types.ts';
import { graphemeCount } from '../foundation.ts';
import type { Row } from '../ports.ts';
import { text } from './support/schema.ts';
import type { SceneTool } from './support/sceneTool.ts';
import { type Json, code, invalidAmount, invalidCurrency, malformed, object, optionalString, parseMinor, fail, resolver, string } from './support/parse.ts';

export const repaymentSchema = {
  type: 'object',
  additionalProperties: false,
  required: ['from', 'to', 'amount', 'currency'],
  properties: {
    amount: text('Amount, decimal string in the currency major unit.'),
    currency: text('ISO 4217 code, usually the settlement currency.'),
    from: text('Member who pays the money back.'),
    note: text('Note, e.g. "微信转账".'),
    to: text('Member who receives the money.'),
  },
};

const repaymentInstructions = `Money one member pays another to settle up is a repayment, not an expense: create a pending repayment card. When suggesting how much to settle, say where the number comes from (the balances in <balances>).`;

export const proposeRepaymentDefinition: ToolDefinition = {
  name: 'propose_repayment',
  execution: 'either',
  label: "还款卡片",
  description: 'Create a pending card for a member paying another member back (not an expense).',
  parameters: repaymentSchema,
  instructions: repaymentInstructions,
};

function validateRepayment(args: Json, participants: Row[]): void {
  const proposal = object(args);
  const from = string(proposal, 'from');
  const to = string(proposal, 'to');
  const amount = string(proposal, 'amount');
  const currency = string(proposal, 'currency');
  optionalString(proposal, 'note');
  const currencyCode = code(currency);
  if (graphemeCount(currencyCode) !== 3) invalidCurrency(currency);
  if (parseMinor(amount, currencyCode) === null) invalidAmount(amount);
  const resolve = resolver(participants);
  if (resolve(from) === resolve(to)) fail('付款人和收款人不能是同一人');
}

export const proposeRepaymentTool: SceneTool = {
  definition: proposeRepaymentDefinition,
  readOnly: false,
  async card(args, { reader, scope, ledgerId }) {
    if (scope !== 'ledger') return malformed();
    if (!ledgerId) malformed();
    const facts = await reader.ledgerFacts(ledgerId!);
    validateRepayment(object(args), (facts?.participants ?? []).filter(p => p.deletedAt == null));
    return { kind: 'repayment', targetLedgerId: null };
  },
};
