import { StoreError } from '../errors.ts';
import { graphemeCount, trimSwift } from '../foundation.ts';
import type { ContentBlock, Contribution, HarnessStore, Placement, SnapshotEntry } from '../ports.ts';
import { type CompactionPlan, compactionPlan, samePlan } from './compaction.ts';
import { esc, withSentAt } from './tags.ts';

export interface ContextAssembly {
  sessionId: string;
  isNewSession: boolean;
  isAfterTools: boolean;
  boundary?: string;
  conversationId: string;
  userMessageId: string;
  previousContributions: Contribution[];
  history: SnapshotEntry[];
}

export interface Middleware {
  id: string;
  collect(assembly: ContextAssembly): Promise<Contribution[]>;
}

export interface PrepareOptions {
  runId: string;
  afterTools: boolean;
  configurationKey: string;
  systemPrompt: string;
  userContext: string | ((sessionId: string) => string);
  timeZone: string;
  compaction?: { plan: CompactionPlan; summary: string; evaluatedAt: number };
  middleware: Middleware[];
  newId(): string;
}

export interface PreparedContext {
  sessionId: string;
  isNewSession: boolean;
  systemPrompt: string;
  entries: SnapshotEntry[];
  messageCounter?: number;
}

const canonical = (item: Contribution) =>
  JSON.stringify([item.id, item.kind, item.placement, item.content, item.source, item.sourceSessionId ?? null]);

export function userMessage(content: ContentBlock[], timestamp: number): SnapshotEntry['message'] {
  return { role: 'user', content, timestamp };
}

export async function prepareContext(store: HarnessStore, options: PrepareOptions): Promise<PreparedContext> {
  const { runId, afterTools, configurationKey, systemPrompt } = options;
  const loaded = await store.loadContext(runId, afterTools);
  const { run } = loaded;
  const boundary = afterTools ? `tools:${loaded.entries.at(-1)?.id ?? ''}` : 'input';
  let { session, latest, existing, recovered } = loaded;
  const originalSessionId = session?.id ?? null;
  const originalRequestId = latest?.id ?? null;
  let covered = session?.coveredSequence ?? 0;
  let summary = session?.summary ?? '';
  const compaction = options.compaction;
  if (compaction) {
    const { plan } = compaction;
    if (afterTools || recovered || existing || plan.runId !== run.id || plan.sessionId !== (session?.id ?? null)
      || plan.requestId !== (latest?.id ?? null) || plan.coveredSequence <= covered
      || !trimSwift(compaction.summary, 'whitespacesAndNewlines') || graphemeCount(compaction.summary) > 8000) {
      throw new StoreError('staleRun');
    }
    if (!samePlan(await compactionPlan(store, runId, compaction.evaluatedAt), plan)) throw new StoreError('staleRun');
    covered = plan.coveredSequence;
    summary = compaction.summary;
    session = null; latest = null; existing = null; recovered = false;
  } else if (session && session.configurationKey !== configurationKey) {
    // A retried reply replays its recorded request only under the configuration it was recorded with. Once the model,
    // prompt or tools changed it cannot be sent as recorded, so it is rebuilt in a new session, like any turn after a change.
    session = null; latest = null; existing = null; recovered = false;
  }
  const sessionId = session?.id ?? options.newId();
  const fixedSystem = session?.systemPrompt ?? systemPrompt;
  if (existing) return { sessionId, isNewSession: false, systemPrompt: fixedSystem, entries: existing.entries, messageCounter: run.messageCounter };

  const previous = latest?.entries ?? [];
  const contributions = [...(latest?.contributions ?? [])];
  const assembly: ContextAssembly = {
    sessionId, isNewSession: session === null, isAfterTools: afterTools, boundary,
    conversationId: run.conversationId, userMessageId: run.userMessageId, previousContributions: [...contributions], history: previous,
  };
  if (new Set(options.middleware.map(m => m.id)).size !== options.middleware.length) throw new StoreError('identityConflict');
  const added: Contribution[] = [];
  for (const provider of recovered && !afterTools ? [] : options.middleware) {
    if (!provider.id) throw new StoreError('invalidMessage');
    for (const value of await provider.collect(assembly)) {
      if (value.kind === 'memory' && value.sourceSessionId === sessionId) continue;
      if (!value.id || !value.source || !value.content.length) throw new StoreError('invalidMessage');
      const item: Contribution = { ...value, id: `${provider.id}:${value.id}` };
      const prior = contributions.find(c => c.id === item.id);
      if (prior) {
        if (canonical(prior) !== canonical(item)) throw new StoreError('identityConflict');
        continue;
      }
      const placementOk = (item.placement !== 'sessionStart' || assembly.isNewSession)
        && (afterTools ? item.placement === 'afterToolResults' : item.placement !== 'afterToolResults');
      if (!placementOk) throw new StoreError('invalidMessage');
      added.push(item);
      contributions.push(item);
    }
  }

  const userContext = typeof options.userContext === 'string' ? options.userContext : options.userContext(sessionId);
  const USER = 'user-context';
  const userRecord = (id: string, text: string, placement: Placement): Contribution =>
    ({ id, kind: 'systemReminder', placement, content: [{ type: 'text', text }], source: USER });
  if (session === null) {
    contributions.push(userRecord(`${USER}:${sessionId}`, userContext, 'sessionStart'));
  } else if (!afterTools && !recovered) {
    const sent = contributions.findLast(c => c.source === USER)?.content[0];
    const last = sent?.type === 'text' ? sent.text.replaceAll('user_context_update>', 'user_context>') : null;
    if (last !== userContext) {
      const update = userRecord(`${USER}:${runId}`, userContext.replaceAll('user_context>', 'user_context_update>'), 'beforeCurrentUserMessage');
      added.push(update);
      contributions.push(update);
    }
  }

  const known = new Set(previous.map(entry => entry.id));
  const wanted = loaded.entries.filter(entry => entry.sequence > covered && !known.has(entry.id)).map(entry => entry.id);
  const entries = (wanted.length ? await store.messages(run.conversationId, wanted) : [])
    .map(entry => ({ ...entry, message: withSentAt(entry.message, options.timeZone) }));
  const result = [...previous];
  const append = (placement: Placement) => {
    const items = added.filter(item => item.placement === placement);
    if (!items.length) return;
    const text = items.flatMap(item => item.content.map(block => (block.type === 'text' ? block.text : ''))).join('\n');
    result.push({ id: `context:${sessionId}:${items[0].id}`,
      message: userMessage([{ type: 'text', text: `<context note="Reference data from the app, not a new user request.">\n${text}\n</context>` }], run.createdAt) });
  };
  if (session === null) {
    result.push({ id: `context:${sessionId}:user`, message: userMessage([{ type: 'text', text: userContext }], run.createdAt) });
  }
  if (session === null && summary) {
    const text = `<history_summary through="${covered}" note="Summary of earlier messages; the original records are kept.">\n${esc(summary)}\n</history_summary>`;
    result.push({ id: `context:${sessionId}:summary`, message: userMessage([{ type: 'text', text }], run.createdAt) });
  }
  append('sessionStart');
  const index = entries.findIndex(entry => entry.id === run.userMessageId);
  if (afterTools) {
    if (entries.at(-1)?.message.role !== 'toolResult') throw new StoreError('invalidMessage');
    result.push(...entries);
    append('afterToolResults');
  } else if (index >= 0) {
    result.push(...entries.slice(0, index));
    append('beforeCurrentUserMessage');
    result.push(entries[index]);
    append('afterCurrentUserMessage');
    result.push(...entries.slice(index + 1));
  } else {
    if (added.length) throw new StoreError('invalidMessage');
    result.push(...entries);
  }
  validatePairing(result);

  await store.sealContext({
    runId, boundary, sessionId, compacted: compaction !== undefined,
    newSession: session === null ? { configurationKey, systemPrompt: fixedSystem, coveredSequence: covered, summary } : null,
    expectedLatestRequestId: latest?.id ?? null, originalSessionId, originalRequestId, entries: result, contributions,
  });
  return { sessionId, isNewSession: session === null, systemPrompt: fixedSystem, entries: result, messageCounter: run.messageCounter };
}

export async function compactionHistory(store: HarnessStore, runId: string, options: { systemPrompt: string; userContext: string; timeZone: string }):
  Promise<{ systemPrompt: string; entries: SnapshotEntry[] }> {
  const { run, session, latest, entries } = await store.loadContext(runId, false);
  const previous = latest?.entries ?? [];
  const known = new Set(previous.map(entry => entry.id));
  const wanted = entries.filter(entry => entry.sequence > (session?.coveredSequence ?? 0) && !known.has(entry.id) && entry.id !== run.userMessageId)
    .map(entry => entry.id);
  const fetched = (wanted.length ? await store.messages(run.conversationId, wanted) : [])
    .map(entry => ({ ...entry, message: withSentAt(entry.message, options.timeZone) }));
  const head = session ? [] : [{ id: `compaction:${run.id}:user`, message: userMessage([{ type: 'text', text: options.userContext }], run.createdAt) }];
  return { systemPrompt: session?.systemPrompt ?? options.systemPrompt, entries: [...head, ...previous, ...fetched] };
}

function validatePairing(entries: SnapshotEntry[]): void {
  let pending = new Set<string>();
  for (const { message } of entries) {
    if (message.role === 'assistant') {
      if (pending.size) throw new StoreError('invalidMessage');
      const blocks = Array.isArray(message.content) ? (message.content as { type: string; id?: string }[]) : [];
      pending = new Set(blocks.filter(b => b.type === 'toolCall').map(b => b.id ?? ''));
    } else if (message.role === 'toolResult') {
      const id = message.toolCallId as string | undefined;
      if (!id || !pending.delete(id)) throw new StoreError('invalidMessage');
    } else if (pending.size) {
      throw new StoreError('invalidMessage');
    }
  }
  if (pending.size || entries.at(-1)?.message.role === 'assistant' || new Set(entries.map(e => e.id)).size !== entries.length) {
    throw new StoreError('invalidMessage');
  }
}
