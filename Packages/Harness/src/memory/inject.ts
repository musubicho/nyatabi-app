import type { Middleware } from '../context/pipeline.ts';
import { attr, element, esc } from '../context/tags.ts';
import type { Contribution, Memory } from '../ports.ts';
import { dimensionOf, feature } from './catalog.ts';

export interface MemoryView {
  records: Memory[];
  touched: string[];
  participants: { id: string; name: string }[];
  now: number;
}

const visible = (m: Memory, now: number) =>
  !m.deleted && (m.expiresAt === null || m.expiresAt > now) && (m.source === 'stated' || m.observations >= 2);
const resident = (m: Memory) => feature(m.feature)?.resident ?? false;
const line = (m: Memory, prefix = '') => `- ${prefix}${esc(m.text)} [${m.feature}]${m.source === 'inferred' ? ' (inferred)' : ''}`;
const own = (m: Memory) => m.subjectParticipantId === null && m.ledgerId === null;

export interface MemoryUse {
  id: string;
  text: string;
  feature: string;
  resident: boolean;
  subject: string | null;
}

export function memoryUsage(view: MemoryView, sessionId: string): MemoryUse[] {
  const dimensions = new Set(view.touched.map(dimensionOf));
  const name = new Map(view.participants.map(p => [p.id, p.name]));
  return view.records.filter(m => visible(m, view.now) && m.sourceSessionId !== sessionId && (m.subjectParticipantId === null || name.has(m.subjectParticipantId))
    && (resident(m) || m.ledgerId !== null ? dimensions.has(dimensionOf(m.feature)) : view.touched.includes(m.feature)))
    .map(m => ({ id: m.id, text: m.text, feature: m.feature, resident: resident(m) || m.ledgerId !== null,
      subject: m.subjectParticipantId === null ? null : name.get(m.subjectParticipantId)! }));
}

export function aboutUser(view: MemoryView, sessionId: string): string[] {
  return view.records.filter(m => own(m) && resident(m) && visible(m, view.now) && m.sourceSessionId !== sessionId).map(m => line(m));
}

export function ledgerMemorySection(view: MemoryView, sessionId: string): string | null {
  const name = new Map(view.participants.map(p => [p.id, p.name]));
  const shown = view.records.filter(m => m.ledgerId !== null && visible(m, view.now) && m.sourceSessionId !== sessionId
    && (m.subjectParticipantId === null || name.has(m.subjectParticipantId)));
  if (!shown.length) return null;
  const lines = [
    ...shown.filter(m => m.subjectParticipantId === null).map(m => line(m, 'me, this trip: ')),
    ...shown.filter(m => m.subjectParticipantId !== null).map(m => line(m, `${esc(name.get(m.subjectParticipantId!)!)}: `)),
  ];
  return element('memory', lines.join('\n'));
}

export function recallMiddleware(view: MemoryView): Middleware {
  return {
    id: 'memory',
    async collect(context) {
      const result: Contribution[] = [];
      for (const m of view.records) {
        if (!own(m) || resident(m)) continue;
        const source = `memory:${m.id}`;
        const prior = context.previousContributions.findLast(c => c.source === source);
        if (prior?.id === `memory:${m.id}:v${m.version}`) continue;
        const shown = visible(m, view.now);
        if (!prior && (!shown || !view.touched.includes(m.feature))) continue;
        const head = `<memory_recall feature="${attr(m.feature)}"`;
        const text = shown
          ? `${head}${m.source === 'inferred' ? ' source="inferred"' : ''}>${esc(m.text)}</memory_recall>`
          : `${head} revoked="true">No longer applies: ${esc(m.text)}</memory_recall>`;
        result.push({
          id: `${m.id}:v${m.version}`, kind: 'memory', placement: 'beforeCurrentUserMessage',
          content: [{ type: 'text', text }], source, sourceSessionId: m.sourceSessionId ?? undefined,
        });
      }
      return result;
    },
  };
}
