import { liveParticipants, myParticipantId } from '../ledger/facts.ts';
import type { ChatScope } from '../context/middlewares.ts';
import type { Env, HarnessStore, LedgerReader, MemoryJobInput } from '../ports.ts';
import type { MemoryView } from './inject.ts';
import { type JevCall, JEV_LIMITS } from '../jev.ts';
import { type JevMessage, type Routing, route } from './jev.ts';

export const memoryText = (message: Record<string, unknown> | undefined): string => {
  const content = message?.content;
  if (typeof content === 'string') return content;
  return Array.isArray(content)
    ? content.flatMap(b => (b?.type === 'text' && !String(b.text).startsWith('<attachment>') ? [String(b.text)] : [])).join('\n')
    : '';
};

async function currentMessage(store: HarnessStore, runId: string): Promise<Omit<MemoryJobInput, 'participants' | 'subjects'> | null> {
  const { run, entries } = await store.loadContext(runId, false);
  const index = entries.findIndex(e => e.id === run.userMessageId);
  if (index < 0) return null;
  const ids = entries.slice(Math.max(0, index - 6), index + 1).map(e => e.id);
  const messages = await store.messages(run.conversationId, ids);
  const user = messages.at(-1)?.message;
  const assistant = messages.slice(0, -1).findLast(m => m.message.role === 'assistant' && memoryText(m.message))?.message;
  return {
    text: memoryText(user),
    assistantText: [...memoryText(assistant)].slice(0, 1000).join(''),
    sentAt: typeof user?.timestamp === 'number' ? user.timestamp : run.createdAt,
  };
}

export async function prepareMemory(store: HarnessStore, reader: LedgerReader, request: { runId: string; scope: ChatScope; env: Env; recover: boolean },
  call: JevCall | undefined, onError: (error: unknown) => void, onQueued: () => void,
  routeOverride?: (message: JevMessage, signal: AbortSignal) => Promise<Routing>): Promise<MemoryView> {
  const { env, scope } = request;
  const ledgerId = scope.kind === 'ledger' ? scope.ledgerId : null;
  const facts = ledgerId ? await reader.ledgerFacts(ledgerId) : null;
  const me = facts ? myParticipantId(facts, env.actorId) : null;
  const participants = facts ? liveParticipants(facts).filter(p => p.id !== me).map(p => ({ id: String(p.id), name: String(p.name) })) : [];
  const view: MemoryView = { records: await store.memories(ledgerId), touched: [], participants, now: env.now };
  if (request.recover) return view;
  const message = await currentMessage(store, request.runId);
  if (!message?.text.trim()) return view;
  try {
    const input = { ...message, participants };
    const signal = AbortSignal.timeout(JEV_LIMITS.routeTimeoutMs);
    const routing = routeOverride ? await routeOverride(input, signal) : await route(call!, input, signal);
    view.touched = routing.touched;
    if (routing.subjects.length) {
      await store.queueMemoryJob(request.runId, { ...message, participants, subjects: routing.subjects });
      onQueued();
    }
  } catch (error) {
    onError(error);
  }
  return view;
}

export async function participantMemory(store: HarnessStore, reader: LedgerReader, ledgerId: string, now: number): Promise<MemoryView> {
  const facts = await reader.ledgerFacts(ledgerId);
  const participants = facts ? liveParticipants(facts).map(p => ({ id: String(p.id), name: String(p.name) })) : [];
  const records = (await store.memories(ledgerId)).filter(m => m.ledgerId === ledgerId && m.subjectParticipantId !== null);
  return { records, touched: [], participants, now };
}
