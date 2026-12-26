import { StoreError } from './errors.ts';
import { newEntityId } from './ids.ts';
import type {
  CompactionState, ContextState, Contribution, HarnessStore, InnerCommit, LedgerFacts, LedgerReader, Memory, MemoryJob, MemoryJobInput, MemoryOp, PendingCall, ProposalCard, Row,
  SealRequest, SnapshotEntry, ToolCommit,
} from './ports.ts';

interface Entry { id: string; sequence: number; runId: string | null; source: string | null; message: Record<string, any> }
interface Request { id: number; sessionId: string; runId: string; boundary: string; compacted: boolean; entries: SnapshotEntry[]; contributions: Contribution[] }
type Session = { id: string; configurationKey: string; systemPrompt: string; coveredSequence: number; summary: string };
type Execution = { resultJSON: string; isError: boolean; errorMessage: string | null };

export type CapsuleOp =
  | { op: 'sealContext'; request: SealRequest }
  | { op: 'checkpoint'; id: string; payload: string }
  | { op: 'commitToolExecution'; commit: ToolCommit; proposalId?: string };

export interface CapsuleSnapshot {
  conversationId: string;
  runs: { id: string; userMessageId: string; status: string; createdAt: number }[];
  transcript: Entry[];
  sessions: Session[];
  requests: Request[];
  executions: (Execution & { assistantMessageId: string; toolCallId: string })[];
  memories?: Memory[];
  reader: {
    ledgers: Record<string, Row | null>;
    facts: Record<string, LedgerFacts | null>;
    activeLedgers: Row[];
    profile: { displayName: string } | null;
    conversations: Record<string, Row | null>;
    references: { id: string; role: string; text: string; createdAt: number }[];
    cards: ProposalCard[];
  };
}

// What a card tool tells the model, as the iOS store does: a proposal waits for the user; an open card waits for the user to tap Open.
const cardStatus = (kind: string) => (kind === 'openScreen' ? 'awaiting_tap' : 'pending_confirmation');

export class CapsuleStore implements HarnessStore {
  transcript: Entry[] = [];
  runs = new Map<string, { id: string; userMessageId: string; status: string; createdAt: number }>();
  sessions: { id: string; configurationKey: string; systemPrompt: string; coveredSequence: number; summary: string }[] = [];
  requests: Request[] = [];
  executions = new Map<string, { resultJSON: string; isError: boolean; errorMessage: string | null }>();
  memoryRows: Memory[] = [];
  jobs: MemoryJob[] = [];
  completed: { runId: string; ops: MemoryOp[] }[] = [];
  skipped: string[] = [];
  ledgerId: string | null = null;
  failed: { runId: string; error: string }[] = [];
  ops: CapsuleOp[] = [];
  cards: ProposalCard[] = [];
  private nextProposal = 1;

  readonly conversationId: string;
  private readonly proposalId: () => string;

  constructor(conversationId: string, proposalId?: () => string) {
    this.conversationId = conversationId;
    this.proposalId = proposalId ?? (() => String(this.nextProposal++));
  }

  begin(runId: string, text: string, userMessageId = `${runId}-user`, timestamp = 1_790_600_000_000): void {
    if ([...this.runs.values()].some(run => run.status === 'running')) throw new StoreError('busy');
    this.runs.set(runId, { id: runId, userMessageId, status: 'running', createdAt: timestamp });
    this.append(userMessageId, runId, null, { role: 'user', content: text, timestamp });
  }

  private append(id: string, runId: string | null, source: string | null, message: Record<string, any>): void {
    this.transcript.push({ id, sequence: Math.max(0, ...this.transcript.map(entry => entry.sequence)) + 1, runId, source, message });
  }

  private run(runId: string) {
    const run = this.runs.get(runId);
    if (!run || run.status !== 'running') throw new StoreError('staleRun');
    return run;
  }

  async loadContext(runId: string, afterTools: boolean): Promise<ContextState> {
    const run = this.run(runId);
    const boundary = afterTools ? `tools:${this.transcript.at(-1)?.id ?? ''}` : 'input';
    const sameUser = [...this.runs.values()].filter(r => r.userMessageId === run.userMessageId).map(r => r.id);
    const prior = this.requests.filter(q => sameUser.includes(q.runId)).at(-1);
    const session = prior ? this.sessions.find(s => s.id === prior.sessionId)! : this.sessions.at(-1) ?? null;
    const latest = session ? this.requests.filter(q => q.sessionId === session.id).at(-1) ?? null : null;
    const existing = this.requests.find(q => q.runId === runId && q.boundary === boundary) ?? null;
    return {
      run: { id: runId, conversationId: this.conversationId, userMessageId: run.userMessageId, createdAt: run.createdAt },
      entries: this.transcript.map(e => ({ id: e.id, sequence: e.sequence })),
      session, latest: latest && { id: latest.id, entries: latest.entries, contributions: latest.contributions },
      existing: existing && { entries: existing.entries }, recovered: prior !== undefined,
    };
  }

  async messages(_conversationId: string, ids: string[]): Promise<SnapshotEntry[]> {
    return ids.map(id => {
      const entry = this.transcript.find(e => e.id === id);
      if (!entry) throw new StoreError('invalidMessage');
      return { id, message: structuredClone(entry.message) as SnapshotEntry['message'] };
    });
  }

  async sealContext(request: SealRequest): Promise<void> {
    this.run(request.runId);
    if (this.requests.some(q => q.runId === request.runId && q.boundary === request.boundary)) throw new StoreError('identityConflict');
    const latest = this.requests.filter(q => q.sessionId === request.sessionId).at(-1)?.id ?? null;
    if (latest !== request.expectedLatestRequestId) throw new StoreError('staleRun');
    if (request.newSession) {
      const current = this.sessions.at(-1);
      const currentRequest = current ? this.requests.filter(q => q.sessionId === current.id).at(-1)?.id ?? null : null;
      if ((current?.id ?? null) !== request.originalSessionId || currentRequest !== request.originalRequestId) throw new StoreError('staleRun');
      this.sessions.push({ id: request.sessionId, ...request.newSession });
    }
    this.ops.push({ op: 'sealContext', request: structuredClone(request) });
    this.requests.push({ id: (this.requests.at(-1)?.id ?? 0) + 1, sessionId: request.sessionId, runId: request.runId, boundary: request.boundary, compacted: request.compacted,
      entries: request.entries, contributions: request.contributions });
  }

  async compactionState(runId: string): Promise<CompactionState> {
    const run = this.run(runId);
    const session = this.sessions.at(-1) ?? null;
    return {
      run: { id: runId, userMessageId: run.userMessageId }, eligible: !this.requests.some(q => this.runs.get(q.runId)?.userMessageId === run.userMessageId),
      session, requestId: session ? this.requests.filter(q => q.sessionId === session.id).at(-1)?.id ?? null : null,
      entries: this.transcript.filter(e => e.sequence > (session?.coveredSequence ?? 0)).map(e => {
        const json = JSON.stringify(e.message);
        return { id: e.id, sequence: e.sequence, payloadBytes: new TextEncoder().encode(json).length, messageJSON: json };
      }),
      lastActivity: null,
    };
  }

  async checkpoint(_conversationId: string, runId: string, id: string, payload: string): Promise<void> {
    this.run(runId);
    const existing = this.transcript.find(e => e.id === id);
    if (existing) {
      if (JSON.stringify(existing.message) !== JSON.stringify(JSON.parse(payload))) throw new StoreError('identityConflict');
      return;
    }
    const message = JSON.parse(payload);
    this.ops.push({ op: 'checkpoint', id, payload });
    const source = message.role === 'toolResult'
      ? [...this.transcript].reverse().find(e => (e.message.content ?? []).some?.((b: any) => b.type === 'toolCall' && b.id === message.toolCallId))?.id ?? null
      : null;
    this.append(id, runId, source, message);
  }

  async commitToolExecution(commit: ToolCommit) {
    this.run(commit.runId);
    const key = `${commit.assistantMessageId}|${commit.toolCallId}`;
    const stored = this.executions.get(key);
    if (stored) {
      if (commit.recoveredRunId) this.append(`recovered:${commit.assistantMessageId}:${commit.toolCallId}`, commit.recoveredRunId, commit.assistantMessageId, JSON.parse(stored.resultJSON));
      return stored;
    }
    const error = 'error' in commit.outcome ? commit.outcome.error : null;
    const proposalId = 'kind' in commit.outcome ? this.proposalId() : undefined;
    // Like the iOS store: an open card is shown, not pending, and is not listed with the proposal cards.
    if (proposalId && 'kind' in commit.outcome && commit.outcome.kind !== 'openScreen') {
      this.cards.push({ id: proposalId, kind: commit.outcome.kind, targetLedgerName: null, state: 'pending', payload: commit.arguments });
    }
    this.ops.push({ op: 'commitToolExecution', commit: structuredClone(commit), ...(proposalId ? { proposalId } : {}) });
    const text = error ?? ('text' in commit.outcome ? commit.outcome.text : JSON.stringify({ proposalId, status: cardStatus('kind' in commit.outcome ? commit.outcome.kind : '') }));
    const result = { role: 'toolResult', toolCallId: commit.toolCallId, toolName: commit.name, content: [{ type: 'text', text }],
      details: {}, isError: error !== null, timestamp: 1_790_600_000_000 };
    const execution = { resultJSON: JSON.stringify(result), isError: error !== null, errorMessage: error };
    this.executions.set(key, execution);
    if (commit.recoveredRunId) this.append(`recovered:${commit.assistantMessageId}:${commit.toolCallId}`, commit.recoveredRunId, commit.assistantMessageId, result);
    return execution;
  }

  async commitInnerCall(commit: InnerCommit) {
    this.run(commit.recoveredRunId ?? commit.runId);
    // Same identity rule as the iOS store: the repl call belongs to this run, or to the run being recovered.
    const source = this.transcript.find(entry => entry.id === commit.assistantMessageId);
    const call = (source?.message.content as any[] | undefined)?.find(block => block.type === 'toolCall' && block.id === commit.toolCallId);
    if (!source || call?.name !== 'repl' || !commit.innerId.startsWith(`${commit.toolCallId}:`) || (!commit.recoveredRunId && source.runId !== commit.runId)) {
      throw new StoreError('invalidMessage');
    }
    const key = `${commit.assistantMessageId}|${commit.innerId}`;
    const stored = this.executions.get(key);
    if (stored) return stored;
    if (!('kind' in commit.outcome)) throw new StoreError('invalidMessage');
    const proposalId = this.proposalId();
    if (commit.outcome.kind !== 'openScreen') this.cards.push({ id: proposalId, kind: commit.outcome.kind, targetLedgerName: null, state: 'pending', payload: commit.arguments });
    const text = JSON.stringify({ proposalId, status: cardStatus(commit.outcome.kind) });
    const result = { role: 'toolResult', toolCallId: commit.innerId, toolName: commit.name, content: [{ type: 'text', text }], details: {}, isError: false, timestamp: 1_790_600_000_000 };
    const execution = { resultJSON: JSON.stringify(result), isError: false, errorMessage: null };
    this.executions.set(key, execution);
    return execution;
  }

  async pendingCalls(): Promise<PendingCall[]> {
    let pending: PendingCall[] = [];
    for (const entry of this.transcript) {
      if (entry.message.role === 'toolResult') pending = pending.filter(p => p.id !== entry.message.toolCallId);
      else if (entry.message.role === 'assistant') {
        pending = (entry.message.content as any[]).filter(b => b.type === 'toolCall')
          .map(b => ({ assistantMessageId: entry.id, id: b.id, name: b.name, arguments: JSON.stringify(b.arguments) }));
      }
    }
    return pending.map(call => {
      const saved = this.executions.get(`${call.assistantMessageId}|${call.id}`);
      return { ...call, ...(saved ? { committedResultJSON: saved.resultJSON } : {}) };
    });
  }

  async memories(ledgerId: string | null): Promise<Memory[]> {
    return this.memoryRows.filter(m => m.ledgerId === null || m.ledgerId === ledgerId);
  }

  async queueMemoryJob(runId: string, input: MemoryJobInput): Promise<void> {
    if (!this.jobs.some(j => j.runId === runId)) this.jobs.push({ runId, ledgerId: this.ledgerId, ...input });
  }

  async nextMemoryJob(): Promise<MemoryJob | null> {
    const done = (runId: string) => this.completed.some(c => c.runId === runId) || this.failed.some(f => f.runId === runId) || this.skipped.includes(runId);
    return this.jobs.find(j => !done(j.runId)) ?? null;
  }

  async completeMemoryJob(runId: string, ops: MemoryOp[]): Promise<void> {
    this.completed.push({ runId, ops });
  }

  async failMemoryJob(runId: string, error: string): Promise<void> {
    this.failed.push({ runId, error });
  }

  async skipMemoryJob(runId: string): Promise<void> {
    this.skipped.push(runId);
  }
}

export function openCapsule(snapshot: CapsuleSnapshot): { store: CapsuleStore; reader: LedgerReader } {
  const store = new CapsuleStore(snapshot.conversationId, () => newEntityId());
  store.transcript = structuredClone(snapshot.transcript);
  store.sessions = structuredClone(snapshot.sessions);
  store.requests = structuredClone(snapshot.requests);
  store.memoryRows = structuredClone(snapshot.memories ?? []);
  for (const run of snapshot.runs) store.runs.set(run.id, { ...run });
  for (const { assistantMessageId, toolCallId, ...execution } of snapshot.executions) store.executions.set(`${assistantMessageId}|${toolCallId}`, execution);
  const data = snapshot.reader;
  const newest = [...data.references].sort((a, b) => b.createdAt - a.createdAt || (b.id < a.id ? -1 : 1));
  const reader: LedgerReader = {
    chatHistory: async () => { throw new Error('Chat history can only be read on the originating device'); },
    ledgerFacts: async id => data.facts[id] ?? null,
    activeLedgers: async () => data.activeLedgers,
    ledger: async id => data.ledgers[id] ?? null,
    profile: async () => data.profile,
    conversation: async id => data.conversations[id] ?? null,
    referenceMessages: async (_conversationId, _until, before, limit) => {
      const start = before === null ? 0 : newest.findIndex(message => message.id === before) + 1;
      return before !== null && start === 0 ? [] : newest.slice(start, start + Math.min(Math.max(limit, 1), 21)).map(({ id, role, text }) => ({ id, role, text }));
    },
    proposalCards: async () => [...data.cards, ...store.cards],
  };
  return { store, reader };
}
