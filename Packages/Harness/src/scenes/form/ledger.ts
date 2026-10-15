import { foundationJSON } from '../../foundation.ts';
import { formInput } from '../../prompts/formBase.ts';
import { decodeLedgerProposal, ledgerSchema } from '../../tools/support/ledgerSchema.ts';
import type { FormScene, FormTool } from '../types.ts';

export const ledgerFormTool: FormTool = {
  name: "fill_ledger_form",
  label: "填写账本表单",
  description: 'Fill every field of the current ledger draft, keeping what the user already entered. Does not save the ledger.',
  resultText: 'The draft is ready; the ledger is saved only after the user taps Create.',
};

export function ledgerFormPrompt(knowsMe: boolean): string {
  return `You fill in the new-ledger form and only handle the current unsaved ledger draft.
When the user describes a trip or gathering, fill the form with fill_ledger_form; when they ask for changes, keep the fields they did not mention.
The tool only fills the draft; the ledger is saved only when the user taps Create. Never say it is created, and never record expenses or touch other ledgers.
members lists companions only, never the user. ${knowsMe ? 'The app already knows the user; do not change myName.' : "The user's name is unknown; never invent myName, and ask briefly when it is missing."}
Never invent details you are unsure of. Form dates use yyyy-MM-dd. Each user message starts with <sent_at>, the user's local time and UTC offset; treat the latest one as now and never echo it.
Reply briefly: say what you filled in or ask for what is missing. Always reply in the language given in <response_language>.`;
}

export interface LedgerFormDraft {
  name: string;
  note: string;
  members: string[];
  currency: string;
  settlementCurrency: string;
  startsOn?: string | null;
  endsOn?: string | null;
  myName?: string | null;
  cover?: string | null;
}

export function ledgerFormInput(draft: LedgerFormDraft, text: string): string {
  const ordered = {
    name: draft.name, note: draft.note, members: draft.members, currency: draft.currency, settlementCurrency: draft.settlementCurrency,
    startsOn: draft.startsOn ?? undefined, endsOn: draft.endsOn ?? undefined, myName: draft.myName ?? undefined, cover: draft.cover ?? undefined,
  };
  return formInput(foundationJSON(ordered, { sortedKeys: false }), text);
}

export const ledgerFormScene: FormScene = {
  kind: 'ledger',
  tool: ledgerFormTool,
  usage: 'ledgerForm',
  event: 'ledger_draft',
  schema: () => ledgerSchema,
  prepare: async request => ({
    trip: false, decode: decodeLedgerProposal, prompt: ledgerFormPrompt(request.knowsMe), input: ledgerFormInput(request.form as LedgerFormDraft, request.text),
  }),
};
