import { receiptContext } from '../../ledger/context.ts';
import { closing, linking, reading, receiptInput } from '../../prompts/formBase.ts';
import { decodeReceiptExpense, expenseSchema, tripExpenseSchema } from '../../tools/proposeExpense.ts';
import type { FormScene, FormTool } from '../types.ts';

export const expenseFormTool: FormTool = {
  name: 'fill_expense_form',
  label: "填写记账表单",
  description: 'Fill the current expense form from the receipt, keeping what the user already entered. Does not save the expense.',
  resultText: 'The form is filled in; the expense is saved only after the user confirms.',
};

export function expenseFormPrompt(trip: boolean): string {
  return `You fill in the expense form for Nyatabi, an app for trips and shared expenses. The user is adding one expense and sends photos of its receipt. Call ${expenseFormTool.name} once with the whole form. The tool only fills the form; the expense is saved only after the user confirms. Never say it is saved.
<form> holds the fields the user already entered. Copy every field in <form> unchanged, and fill the fields it leaves out from the receipt.
${reading}
When <form> has no payer, use the current user. Leave consumers, treat, shares and guests as <form> has them, and out when it has none; the app then splits among the regular members.
${trip ? `${linking}\n` : ''}If the images are not a receipt or the total cannot be read, do not call the tool and say what is wrong.
${closing}`;
}

export const expenseFormScene: FormScene = {
  kind: 'expense',
  tool: expenseFormTool,
  usage: 'expenseForm',
  event: 'expense_draft',
  schema: trip => (trip ? tripExpenseSchema : expenseSchema),
  prepare: async (request, { reader }) => {
    const ledgerId = request.ledgerId ?? '';
    const context = await receiptContext(reader, request.env, ledgerId);
    const validation = { reader, env: request.env, conversationId: request.conversationId };
    return {
      trip: context.trip,
      decode: (args: unknown) => decodeReceiptExpense(args, ledgerId, validation),
      prompt: expenseFormPrompt(context.trip),
      input: receiptInput(context.text, request.form as Record<string, unknown>, request.text),
    };
  },
};
