import type { Reads } from '../modes/types.ts';
import type { Env, LedgerReader } from '../ports.ts';
import type { SceneTool } from '../tools/support/sceneTool.ts';

export type ChatKind = 'trip' | 'ledger' | 'home' | 'group';

export type FormKind = 'ledger' | 'plan' | 'receipt' | 'expense';

export type UsageKind = 'turn' | 'memory' | 'jev' | 'compaction' | 'ledgerForm' | 'planForm' | 'receipt' | 'expenseForm';

export interface ChatOptions {
  trip: boolean;
  webSearch: boolean;
  reference: boolean;
  readOnly: boolean;
  cloudEnabled: boolean;
}

export interface ChatScene {
  kind: 'ledger' | 'home' | 'group';
  memory?: 'participants';
  /** Set when the chat's read tools come from the mode (classic or code); the group chat lists its own. */
  reads?: Reads;
  /** The system prompt for the tools the model will call. */
  prompt(options: ChatOptions, tools: readonly SceneTool[]): string;
  /** The tools the scene offers, before a mode turns them into model tools. */
  tools(options: ChatOptions): SceneTool[];
}

export interface FormTool {
  name: string;
  label: string;
  description: string;
  resultText: string;
}

export interface PlanTrip {
  startsOn?: string | null;
  endsOn?: string | null;
  timeZone?: string | null;
}

export interface FormRequest {
  conversationId: string;
  env: Env;
  knowsMe: boolean;
  form: unknown;
  text: string;
  trip?: PlanTrip;
  ledgerId?: string;
  images?: { mimeType: string; data: string }[];
}

export interface FormContext {
  reader: LedgerReader;
}

export interface FormRun {
  trip: boolean;
  decode(args: unknown): unknown;
  prompt: string;
  input: string;
}

export interface FormScene {
  kind: FormKind;
  tool: FormTool;
  usage: Extract<UsageKind, 'ledgerForm' | 'planForm' | 'receipt' | 'expenseForm'>;
  event: 'ledger_draft' | 'plan_draft' | 'receipt_draft' | 'expense_draft';
  schema(trip: boolean): Record<string, unknown>;
  prepare(request: FormRequest, context: FormContext): Promise<FormRun>;
}
