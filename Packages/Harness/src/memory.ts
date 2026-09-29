import { StoreError } from './errors.ts';
import { foundationJSON, graphemeCount, trimSwift } from './foundation.ts';
import type { Memory, MemoryCandidate, MemoryJob } from './ports.ts';

export function memoryInput(job: MemoryJob, memories: Memory[]): string {
  const existing = memories.filter(m => !m.deleted && m.ledgerId === job.ledgerId).slice(0, 40).map(m => ({ key: m.key, text: m.text }));
  return foundationJSON({ scope: job.ledgerId === null ? 'user' : 'ledger', userText: job.text, existing });
}

export function parseCandidates(output: string, job: MemoryJob): MemoryCandidate[] {
  const parsed = JSON.parse(output) as { memories?: unknown };
  if (!Array.isArray(parsed?.memories)) throw new StoreError('invalidMessage');
  const candidates = parsed.memories.map(item => {
    const value = item as Record<string, unknown>;
    if (typeof value.key !== 'string' || typeof value.text !== 'string' || typeof value.evidence !== 'string'
      || (value.operation !== 'remember' && value.operation !== 'forget')) throw new StoreError('invalidMessage');
    return { key: value.key, text: value.text, evidence: value.evidence, operation: value.operation } as MemoryCandidate;
  });
  if (candidates.length > 5 || new Set(candidates.map(c => c.key)).size !== candidates.length) throw new StoreError('invalidMessage');
  for (const c of candidates) {
    const valid = /^[a-z][a-z0-9_.-]{0,63}$/.test(c.key) && trimSwift(c.evidence, 'whitespacesAndNewlines') !== ''
      && job.text.includes(c.evidence) && graphemeCount(c.evidence) <= 1024 && graphemeCount(c.text) <= 500
      && (c.operation === 'forget' || trimSwift(c.text, 'whitespacesAndNewlines') !== '');
    if (!valid) throw new StoreError('invalidMessage');
  }
  return candidates;
}
