import type { ChatScope } from '../context/middlewares.ts';
import { type ModeName, modeTools } from '../modes/index.ts';
import { pollTool } from '../modes/code/repl.ts';
import type { Row } from '../ports.ts';
import type { SceneTool } from '../tools/support/sceneTool.ts';
import type { ToolDefinition } from '../tools/support/types.ts';
import { expenseFormScene } from './form/expense.ts';
import { ledgerFormScene } from './form/ledger.ts';
import { planFormScene } from './form/plan.ts';
import { groupScene } from './group/scene.ts';
import { homeScene } from './home/scene.ts';
import { ledgerScene } from './ledger/scene.ts';
import { receiptScene } from './receipt/scene.ts';
import type { ChatKind, ChatScene, FormKind, FormScene } from './types.ts';

export type { ChatKind, ChatOptions, ChatScene, FormKind, FormScene, PlanTrip, UsageKind } from './types.ts';
export type { LedgerFormDraft } from './form/ledger.ts';
export type { PlanFormDraft } from './form/plan.ts';

const chatScenes: Record<ChatKind, { scene: ChatScene; trip: boolean }> = {
  trip: { scene: ledgerScene, trip: true },
  ledger: { scene: ledgerScene, trip: false },
  home: { scene: homeScene, trip: false },
  group: { scene: groupScene, trip: true },
};

const formScenes: Record<FormKind, FormScene> = { ledger: ledgerFormScene, plan: planFormScene, receipt: receiptScene, expense: expenseFormScene };

export const chatScene = (kind: ChatKind) => chatScenes[kind];

export const chatKind = (scope: ChatScope['kind'], ledger: Row | null): ChatKind =>
  scope === 'ledger' ? (ledger?.startsOn != null ? 'trip' : 'ledger') : scope;

export const formScene = (kind: FormKind) => formScenes[kind];

// These take the mode explicitly; code mode is the default because classic goes away at release.
export function chatTools(kind: ChatKind, reference = true, readOnly = false, cloudEnabled = false, mode: ModeName = 'code'): SceneTool[] {
  const { scene, trip } = chatScene(kind);
  return modeTools(scene, { trip, webSearch: false, reference, readOnly, cloudEnabled }, mode);
}

/** What the model can call in a chat, with the functions inside repl in place of repl and poll. */
export function chatFunctions(kind: ChatKind, reference = true, readOnly = false, cloudEnabled = false, mode: ModeName = 'code'): SceneTool[] {
  return chatTools(kind, reference, readOnly, cloudEnabled, mode).flatMap(tool => tool.functions ?? [tool]).filter(tool => tool !== pollTool);
}

export function toolDefinitions(kind: ChatKind, reference = true, readOnly = false, cloudEnabled = false, mode: ModeName = 'code'): ToolDefinition[] {
  return chatTools(kind, reference, readOnly, cloudEnabled, mode).map(tool => tool.definition);
}

export function chatSystemPrompt(kind: ChatKind, webSearch = false, reference = true, readOnly = false, cloudEnabled = false, mode: ModeName = 'code'): string {
  const { scene, trip } = chatScene(kind);
  const options = { trip, webSearch, reference, readOnly, cloudEnabled };
  return scene.prompt(options, modeTools(scene, options, mode));
}

export function formToolDefinitions(kind: FormKind, trip = false) {
  const { tool, schema } = formScene(kind);
  return [{ name: tool.name, description: tool.description, parameters: schema(trip) }];
}
