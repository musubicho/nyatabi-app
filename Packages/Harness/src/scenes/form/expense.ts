import { receiptContext } from '../../ledger/context.ts';
import { closing, linking, reading, receiptInput } from '../../prompts/formBase.ts';
import { decodeReceiptExpense, expenseSchema, tripExpenseSchema } from '../../tools/proposeExpense.ts';
import { fail } from '../../tools/support/parse.ts';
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

export function spokenExpensePrompt(trip: boolean): string {
  return `You record one expense for Nyatabi, an app for trips and shared expenses. The user said it aloud, and the text comes from speech recognition, so it may contain homophones or misheard names (for example 评分 for 平分). Read it as the user meant it. Call ${expenseFormTool.name} once with the whole expense; the app saves it right away.
Take the amount and currency from what was said, defaulting to the ledger currency. Use the current user as payer unless the user names another payer. When the user names who took part, consumers are those people plus the current user unless the user says they were not part of it; omit consumers when nobody is named, and the app splits among the regular members. Use treat when someone treats and shares for an uneven split.
Use only names from <members>, matching a nickname or misheard name to the closest member. Never declare guests: leave out anyone who is not a member and name them in your reply.
Write merchant as what the money was for. Use a category ID from the schema, preferring the ones listed first in <categories>. Set occurred_at only when the user says when it happened.
${trip ? `${linking}\n` : ''}If no amount was said, do not call the tool and say the amount is missing.
The ledger, its members and the current user come from <context>. The latest <sent_at> is the user's local time; never echo it.
Reply with one short sentence in the language given in <response_language>.`;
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
    const spoken = !request.images?.length;
    return {
      trip: context.trip,
      decode: (args: unknown) => {
        if (spoken && Array.isArray((args as { guests?: unknown })?.guests) && (args as { guests: unknown[] }).guests.length) {
          fail('A spoken expense never adds guests. Leave out anyone who is not a member and name them in your reply.');
        }
        return decodeReceiptExpense(args, ledgerId, validation);
      },
      prompt: spoken ? spokenExpensePrompt(context.trip) : expenseFormPrompt(context.trip),
      input: receiptInput(context.text, request.form as Record<string, unknown>, request.text),
    };
  },
};
