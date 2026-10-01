import { StoreError } from '../errors.ts';
import { foundationJSON, graphemeCount, trimSwift } from '../foundation.ts';
import type { Memory, MemoryJob, MemoryOp } from '../ports.ts';
import type { Classified } from './jev.ts';

const DAY = 86_400_000;
const subjectKey = (participantId: string | null) => participantId ?? 'self';

export function operatorInput(job: MemoryJob, routed: Classified[], existing: Memory[]): string {
  const name = (participantId: string | null) => job.participants.find(p => p.id === participantId)?.name;
  return foundationJSON({
    userText: job.text,
    assistantText: job.assistantText,
    routed: routed.map(r => ({ subject: subjectKey(r.participantId), ...(r.participantId ? { name: name(r.participantId) } : {}),
      feature: r.feature, source: r.source, lifetime: r.lifetime })),
    retracting: job.subjects.filter(s => s.retract).map(s => subjectKey(s.participantId)),
    existing: existing.map(m => ({ id: m.id, subject: subjectKey(m.subjectParticipantId), feature: m.feature, text: m.text })),
  });
}

export function relatedMemories(job: MemoryJob, memories: Memory[]): Memory[] {
  const subjects = new Set(job.subjects.map(s => subjectKey(s.participantId)));
  return memories.filter(m => !m.deleted && (job.ledgerId !== null || m.subjectParticipantId === null) && subjects.has(subjectKey(m.subjectParticipantId)));
}

function resolveOp(raw: Record<string, unknown>, job: MemoryJob, routed: Classified[], byId: Map<string, Memory>): MemoryOp | null {
  const evidence = typeof raw.evidence === 'string' ? raw.evidence : '';
  if (!trimSwift(evidence, 'whitespacesAndNewlines') || !job.text.includes(evidence) || graphemeCount(evidence) > 1024) return null;
  const text = typeof raw.text === 'string' ? trimSwift(raw.text, 'whitespacesAndNewlines') : '';
  const textOk = text !== '' && graphemeCount(text) <= 200;
  if (raw.op === 'add') {
    const item = routed.find(r => subjectKey(r.participantId) === raw.subject && r.feature === raw.feature);
    if (!item || !textOk || (item.lifetime === 'trip' && job.ledgerId === null)) return null;
    return {
      op: 'add', subjectParticipantId: item.participantId, ledgerId: item.participantId === null && item.lifetime !== 'trip' ? null : job.ledgerId,
      feature: item.feature, lifetime: item.lifetime, source: item.source,
      expiresAt: item.recentDays ? job.sentAt + item.recentDays * DAY : null, text, evidence,
    };
  }
  const id = typeof raw.id === 'string' ? raw.id : '';
  const memory = byId.get(id);
  if (!memory) return null;
  if (raw.op === 'update') {
    if (!textOk) return null;
    const stated = routed.some(r => r.participantId === memory.subjectParticipantId && r.feature === memory.feature && r.source === 'stated');
    return { op: 'update', id, text, evidence, source: stated ? 'stated' : null };
  }
  return raw.op === 'reinforce' || raw.op === 'delete' ? { op: raw.op, id, evidence } : null;
}

// One bad op (a paraphrased quote, a feature Jev did not route) is dropped on its own so the valid ones from the same message still land.
export function parseOps(output: string, job: MemoryJob, routed: Classified[], existing: Memory[]): MemoryOp[] {
  const json = /\{[\s\S]*\}/.exec(output)?.[0] ?? output;
  const parsed = JSON.parse(json) as { ops?: unknown };
  if (!Array.isArray(parsed?.ops)) throw new StoreError('invalidMessage');
  const byId = new Map(existing.map(m => [m.id, m]));
  const seen = new Set<string>();
  const result: MemoryOp[] = [];
  for (const raw of (parsed.ops as Record<string, unknown>[]).slice(0, 5)) {
    const op = raw && typeof raw === 'object' ? resolveOp(raw, job, routed, byId) : null;
    if (!op || (op.op !== 'add' && seen.has(op.id))) continue;
    if (op.op !== 'add') seen.add(op.id);
    result.push(op);
  }
  return result;
}
