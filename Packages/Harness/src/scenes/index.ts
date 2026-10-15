import type { ChatScope } from '../context/middlewares.ts';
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

export function chatTools(kind: ChatKind, reference = true, readOnly = false, cloudEnabled = false): SceneTool[] {
  const { scene, trip } = chatScene(kind);
  return scene.tools({ trip, webSearch: false, reference, readOnly, cloudEnabled });
}

export function toolDefinitions(kind: ChatKind, reference = true, readOnly = false, cloudEnabled = false): ToolDefinition[] {
  return chatTools(kind, reference, readOnly, cloudEnabled).map(tool => tool.definition);
}

export function chatSystemPrompt(kind: ChatKind, webSearch = false, reference = true, readOnly = false, cloudEnabled = false): string {
  const { scene, trip } = chatScene(kind);
  return scene.prompt({ trip, webSearch, reference, readOnly, cloudEnabled });
}

export function formToolDefinitions(kind: FormKind, trip = false) {
  const { tool, schema } = formScene(kind);
  return [{ name: tool.name, description: tool.description, parameters: schema(trip) }];
}
