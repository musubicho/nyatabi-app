import { foundationJSON } from '../foundation.ts';
import type { HarnessStore } from '../ports.ts';

export interface CompactionPlan {
  runId: string;
  sessionId: string | null;
  requestId: number | null;
  coveredSequence: number;
  input: string;
}

export async function compactionPlan(store: HarnessStore, runId: string, now: number): Promise<CompactionPlan | null> {
  const state = await store.compactionState(runId);
  if (!state.eligible) return null;
  const entries = state.entries;
  const roles = entries.map(entry => JSON.parse(entry.messageJSON) as { role?: string; stopReason?: string });
  const users = roles.flatMap((message, index) => (message.role === 'user' ? [index] : []));
  const current = entries.at(-1);
  if (users.length <= 3 || !current || current.id !== state.run.userMessageId) return null;
  const end = users[users.length - 3];
  const older = entries.slice(0, end);
  const last = older.at(-1);
  if (!last || roles[end - 1].role !== 'assistant' || roles[end - 1].stopReason !== 'stop') return null;
  const size = entries.reduce((sum, entry) => sum + entry.payloadBytes, 0);
  const lastActivity = state.lastActivity ?? now;
  if (!(size >= 96_000 || (size >= 24_000 && now - lastActivity >= 30 * 60 * 1000))) return null;
  const messages = older.map(entry => `{"id":${foundationJSON(entry.id)},"message":${entry.messageJSON},"sequence":${entry.sequence}}`);
  const input = `{"messages":[${messages.join(',')}],"previousSummary":${foundationJSON(state.session?.summary ?? '')}}`;
  return { runId: state.run.id, sessionId: state.session?.id ?? null, requestId: state.requestId, coveredSequence: last.sequence, input };
}

export function samePlan(a: CompactionPlan | null, b: CompactionPlan): boolean {
  return a !== null && a.runId === b.runId && a.sessionId === b.sessionId && a.requestId === b.requestId
    && a.coveredSequence === b.coveredSequence && a.input === b.input;
}
