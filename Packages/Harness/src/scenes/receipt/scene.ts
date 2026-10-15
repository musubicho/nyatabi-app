import { receiptContext } from '../../ledger/context.ts';
import { closing, linking, reading, receiptInput } from '../../prompts/formBase.ts';
import { decodeReceiptExpense, expenseSchema, tripExpenseSchema } from '../../tools/proposeExpense.ts';
import type { FormScene, FormTool } from '../types.ts';

export const receiptTool: FormTool = {
  name: 'propose_expense',
  label: "记账卡片",
  description: 'Propose one expense read from the receipt, with items for its lines. Does not save the expense.',
  resultText: 'The proposal is ready; the expense is saved only after the user confirms.',
};

export function receiptPrompt(trip: boolean): string {
  return `You read receipts for Nyatabi, an app for trips and shared expenses. The user sends photos of one receipt, sometimes with a note. Call ${receiptTool.name} once with what the receipt says. The proposal is saved only after the user confirms; never say it is saved.
${reading}
Use the current user as payer unless the note names another member. Leave consumers, treat, shares and guests out unless the note says who shared, who treated or who joined; the app then splits among the regular members. Resolve names in the note against <members>.
${trip ? `${linking}\n` : ''}If the images are not a receipt or the total cannot be read, do not call the tool and say what is wrong. A booking confirmation is not a receipt: do not call the tool, and tell the user to send it in the chat instead.
${closing}`;
}

export const receiptScene: FormScene = {
  kind: 'receipt',
  tool: receiptTool,
  usage: 'receipt',
  event: 'receipt_draft',
  schema: trip => (trip ? tripExpenseSchema : expenseSchema),
  prepare: async (request, { reader }) => {
    const ledgerId = request.ledgerId ?? '';
    const context = await receiptContext(reader, request.env, ledgerId);
    const validation = { reader, env: request.env, conversationId: request.conversationId };
    return {
      trip: context.trip,
      decode: (args: unknown) => decodeReceiptExpense(args, ledgerId, validation),
      prompt: receiptPrompt(context.trip),
      input: receiptInput(context.text, null, request.text),
    };
  },
};
