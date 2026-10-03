/** Wire identities are strings: neither HLCs nor database ids are JS numbers. */
export interface LedgerRequirement {
  ledgerId: string;
  actionIds: string[];
}

export interface RequirementBatch {
  revision: number;
  index: number;
  count: number;
  digest: string;
  ledgers: LedgerRequirement[];
}

export type ExecutionPhase = 'clientRunning' | 'handoffPending' | 'waitingForSync' | 'serverRunning' | 'complete' | 'failed' | 'aborted';

export interface ExecutionState {
  runId: string;
  owner: 'client' | 'server';
  actorId: string;
  epoch: number;
  phase: ExecutionPhase;
  leaseExpiresAt: number;
  checkpointSeq: number;
  requirementRevision: number;
  missing: LedgerRequirement[];
  error: string | null;
}

/** The same sorted encoding is used by Swift and Node to seal a batched manifest. */
export function canonicalRequirements(ledgers: LedgerRequirement[]): string {
  const merged = new Map<string, Set<string>>();
  for (const { ledgerId, actionIds } of ledgers) {
    const ids = merged.get(ledgerId) ?? new Set<string>();
    actionIds.forEach(id => ids.add(id));
    merged.set(ledgerId, ids);
  }
  return JSON.stringify([...merged].sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0)
    .map(([ledgerId, ids]) => [ledgerId, [...ids].sort()]));
}

export function mergeRequirements(...lists: LedgerRequirement[][]): LedgerRequirement[] {
  return (JSON.parse(canonicalRequirements(lists.flat())) as [string, string[]][])
    .map(([ledgerId, actionIds]) => ({ ledgerId, actionIds }));
}
