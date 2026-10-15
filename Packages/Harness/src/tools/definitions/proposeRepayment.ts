import type { ToolDefinition } from '../support/types.ts';
import { text } from '../support/schema.ts';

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
