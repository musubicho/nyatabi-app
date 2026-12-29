import type { Row } from './journal.ts';
import type { ResolvedPlace } from './tools/support/turnPlaces.ts';

export type { Row };

export interface ApplePlaceSearch {
  query: string;
  latitude: number;
  longitude: number;
  language: string;
}

// A stop a script found in the track, to look up places near.
export interface FootprintSpot { fromMs: number; toMs: number; latitude: number; longitude: number }

// track: every recorded point in [fromMs, toMs] and the system visits. places: area names and nearby Apple Maps places per spot.
// backfill: stays with no spend of ledgerId near them, plus the ones already recorded.
export type FootprintRequest =
  | { need: 'track'; fromMs: number; toMs: number }
  | { need: 'places'; spots: FootprintSpot[] }
  | { need: 'backfill'; fromMs: number; toMs: number; ledgerId: string };

export interface Env {
  now: number;
  locale: string;
  timeZone: string;
  actorId: string;
}

export type ContentBlock = { type: 'text'; text: string } | { type: 'image'; data: string; mimeType: string };

export type ModelMessage = Record<string, unknown> & { role: 'user' | 'assistant' | 'toolResult' };

export interface SnapshotEntry {
  id: string;
  message: ModelMessage;
}

export type Placement = 'sessionStart' | 'beforeCurrentUserMessage' | 'afterCurrentUserMessage' | 'afterToolResults';

export interface Contribution {
  id: string;
  kind: 'sessionContext' | 'memory' | 'systemReminder' | 'visualMessage';
  placement: Placement;
  content: ContentBlock[];
  source: string;
  sourceSessionId?: string;
}

export interface ExpenseRows {
  expense: Row;
  lines: Row[];
  consumers: Row[];
  payments: Row[];
}

export interface LedgerFacts {
  ledger: Row;
  exchangeRates: Row[];
  participants: Row[];
  members: Row[];
  places: Row[];
  expenses: ExpenseRows[];
  transfers: Row[];
  plans: Row[];
  alternatives?: Row[];
  reimbursements?: Row[];
}

export interface ProposalCard {
  id: string;
  kind: string;
  targetLedgerName: string | null;
  state: string | null;
  payload: string | null;
  requestedBy?: string | null;
}

export interface LedgerReader {
  chatHistory(runId: string, operation: 'search' | 'read', arguments_: Record<string, unknown>): Promise<Record<string, unknown>>;
  ledgerFacts(ledgerId: string): Promise<LedgerFacts | null>;
  activeLedgers(): Promise<Row[]>;
  ledger(ledgerId: string): Promise<Row | null>;
  profile(): Promise<{ displayName: string } | null>;
  conversation(conversationId: string): Promise<Row | null>;
  referenceMessages(conversationId: string, until: string, before: string | null, limit: number): Promise<{ id: string; role: string; text: string }[]>;
  proposalCards(conversationId: string): Promise<ProposalCard[]>;
  /** Current values of the catalog's settings by id: global ones, plus that ledger's when ledgerId is set. Hosts without settings omit it. */
  appSettings?(ledgerId: string | null): Promise<Record<string, string | number | boolean | null> | null>;
  /** A page of a table file attached in the run's chat ({ file, sheet?, offset?, limit? }); mistakes the script can fix come back as { error }. */
  readFile?(runId: string, arguments_: Record<string, unknown>): Promise<Record<string, unknown> & { error?: unknown }>;
}

export interface ContextSession {
  id: string;
  configurationKey: string;
  systemPrompt: string;
  coveredSequence: number;
  summary: string;
}

export interface ContextState {
  run: { id: string; conversationId: string; userMessageId: string; createdAt: number; messageCounter?: number };
  entries: { id: string; sequence: number }[];
  session: ContextSession | null;
  latest: { id: number; entries: SnapshotEntry[]; contributions: Contribution[] } | null;
  existing: { entries: SnapshotEntry[] } | null;
  recovered: boolean;
}

export interface SealRequest {
  runId: string;
  boundary: string;
  sessionId: string;
  compacted: boolean;
  newSession: { configurationKey: string; systemPrompt: string; coveredSequence: number; summary: string } | null;
  expectedLatestRequestId: number | null;
  originalSessionId: string | null;
  originalRequestId: number | null;
  entries: SnapshotEntry[];
  contributions: Contribution[];
}

export interface CompactionEntry {
  id: string;
  sequence: number;
  payloadBytes: number;
  messageJSON: string;
}

export interface CompactionState {
  run: { id: string; userMessageId: string };
  eligible: boolean;
  session: ContextSession | null;
  requestId: number | null;
  entries: CompactionEntry[];
  lastActivity: number | null;
}

export type MemoryLifetime = 'long' | 'trip' | 'recent';
export type MemorySource = 'stated' | 'inferred';

export interface Memory {
  id: string;
  version: number;
  subjectParticipantId: string | null;
  ledgerId: string | null;
  feature: string;
  lifetime: MemoryLifetime;
  source: MemorySource;
  observations: number;
  expiresAt: number | null;
  text: string;
  deleted: boolean;
  sourceSessionId: string | null;
}

export interface MemorySubjectHit {
  participantId: string | null;
  fact: boolean;
  retract: boolean;
}

export interface MemoryJobInput {
  text: string;
  assistantText: string;
  sentAt: number;
  participants: { id: string; name: string }[];
  subjects: MemorySubjectHit[];
  speakerId?: string;
  lifetimes?: MemoryLifetime[];
}

export interface MemoryJob extends MemoryJobInput {
  runId: string;
  ledgerId: string | null;
}

export type MemoryOp =
  | { op: 'add'; subjectParticipantId: string | null; ledgerId: string | null; feature: string; lifetime: MemoryLifetime; source: MemorySource;
      expiresAt: number | null; text: string; evidence: string }
  | { op: 'update'; id: string; text: string; evidence: string; source: MemorySource | null }
  | { op: 'reinforce'; id: string; evidence: string }
  | { op: 'delete'; id: string; evidence: string };

/** An operation from the app catalog for the app to run now (a direct one): its arguments are already checked against the catalog. */
export interface OperationRequest { id: string; args: Record<string, unknown>; ledgerId: string | null; call: string }
/** What the app ran: a line for the chat, the value the script gets, and what undoing it takes (the app's own, kept on the message). */
export type OperationReply = { summary: string; result?: unknown; undo?: unknown } | { error: string };

export type ToolOutcome = { kind: 'proposal' | 'expenseChanges' | 'repayment' | 'ledgerProposal' | 'planProposal' | 'planChanges' | 'booking' | 'poll' | 'pollPlaces' | 'settingsChange' | 'actionProposal' | 'importProposal' | 'feedback' | 'uiCard' | 'operationDone' | 'operationProposal'; targetLedgerId: string | null; places?: Record<string, ResolvedPlace>; /** What the message stores instead of the call's arguments (a uiCard's compiled program and tree). */ payload?: string } | { text: string; card?: string; cardKind?: 'expenseBackfill'; choice?: boolean } | { error: string };

export interface ToolCommit {
  conversationId: string;
  runId: string;
  assistantMessageId: string;
  toolCallId: string;
  name: string;
  arguments: string;
  outcome: ToolOutcome;
  recoveredRunId?: string;
}

/** A proposal made by a repl script: keyed by innerId (`<repl call id>:<n>`), so the same call committed again returns the first result. */
export interface InnerCommit {
  conversationId: string;
  runId: string;
  /** The assistant message and repl call that started the script. */
  assistantMessageId: string;
  toolCallId: string;
  innerId: string;
  name: string;
  arguments: string;
  outcome: ToolOutcome;
  /** Set while recovering: the repl call belongs to an earlier run of the same message. */
  recoveredRunId?: string;
}

export interface PendingCall {
  /** Already durable, but missing its transcript checkpoint. Recovery must not execute it again. */
  committedResultJSON?: string;
  assistantMessageId: string;
  id: string;
  name: string;
  arguments: string;
}

export interface HarnessStore {
  loadContext(runId: string, afterTools: boolean): Promise<ContextState>;
  messages(conversationId: string, ids: string[]): Promise<SnapshotEntry[]>;
  sealContext(request: SealRequest): Promise<void>;
  compactionState(runId: string): Promise<CompactionState>;
  checkpoint(conversationId: string, runId: string, id: string, payload: string): Promise<void>;
  commitToolExecution(commit: ToolCommit): Promise<{ resultJSON: string; isError: boolean; errorMessage: string | null }>;
  /** Only stores that run code mode implement it. */
  commitInnerCall?(commit: InnerCommit): Promise<{ resultJSON: string; isError: boolean; errorMessage: string | null }>;
  pendingCalls(conversationId: string): Promise<PendingCall[]>;
  memories(ledgerId: string | null): Promise<Memory[]>;
  queueMemoryJob(runId: string, input: MemoryJobInput): Promise<void>;
  nextMemoryJob(): Promise<MemoryJob | null>;
  completeMemoryJob(runId: string, ops: MemoryOp[]): Promise<void>;
  failMemoryJob(runId: string, error: string): Promise<void>;
  skipMemoryJob(runId: string): Promise<void>;
}
