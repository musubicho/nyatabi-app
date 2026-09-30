import { foundationJSON } from '../foundation.ts';
import type { HarnessStore } from '../ports.ts';

export interface CompactionPlan {
  runId: string;
  sessionId: string | null;
  requestId: number | null;
  coveredSequence: number;
  keptFrom: number;
  input: string;
}

type Usage = { input?: number; cacheRead?: number; cacheWrite?: number; request?: { input: number; cacheRead: number; cacheWrite: number } };

export const CONTEXT_TOKEN_CAP = 200_000;

function requestTokens(roles: { role?: string; usage?: Usage }[]): number {
  const usage = roles.findLast(message => message.role === 'assistant' && message.usage)?.usage;
  const counted = usage?.request ?? usage;
  return counted ? (counted.input ?? 0) + (counted.cacheRead ?? 0) + (counted.cacheWrite ?? 0) : 0;
}

export async function compactionPlan(store: HarnessStore, runId: string, now: number, tokenCap = CONTEXT_TOKEN_CAP): Promise<CompactionPlan | null> {
  const state = await store.compactionState(runId);
  if (!state.eligible) return null;
  const entries = state.entries;
  const roles = entries.map(entry => JSON.parse(entry.messageJSON) as { role?: string; stopReason?: string; usage?: Usage });
  const users = roles.flatMap((message, index) => (message.role === 'user' ? [index] : []));
  const current = entries.at(-1);
  if (users.length <= 3 || !current || current.id !== state.run.userMessageId) return null;
  const end = users[users.length - 3];
  const older = entries.slice(0, end);
  const last = older.at(-1);
  if (!last || roles[end - 1].role !== 'assistant' || roles[end - 1].stopReason !== 'stop') return null;
  const size = entries.reduce((sum, entry) => sum + entry.payloadBytes, 0);
  const lastActivity = state.lastActivity ?? now;
  const nearCap = requestTokens(roles) >= tokenCap * 0.8;
  if (!(nearCap || size >= 96_000 || (size >= 24_000 && now - lastActivity >= 30 * 60 * 1000))) return null;
  const messages = older.map(entry => `{"id":${foundationJSON(entry.id)},"message":${entry.messageJSON},"sequence":${entry.sequence}}`);
  const input = `{"messages":[${messages.join(',')}],"previousSummary":${foundationJSON(state.session?.summary ?? '')}}`;
  const keptFrom = (JSON.parse(entries[end].messageJSON) as { timestamp?: number }).timestamp ?? now;
  return { runId: state.run.id, sessionId: state.session?.id ?? null, requestId: state.requestId, coveredSequence: last.sequence, keptFrom, input };
}

export function samePlan(a: CompactionPlan | null, b: CompactionPlan): boolean {
  return a !== null && a.runId === b.runId && a.sessionId === b.sessionId && a.requestId === b.requestId
    && a.coveredSequence === b.coveredSequence && a.input === b.input;
}
