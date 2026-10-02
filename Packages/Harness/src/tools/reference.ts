import { esc } from '../context/tags.ts';
import { graphemeCount } from '../foundation.ts';
import type { LedgerReader, ToolOutcome } from '../ports.ts';

export const READ_TOOLS = new Set(['read_reference_conversation', 'get_current_location']);

export const referenceSchema = {
  type: 'object',
  additionalProperties: false,
  properties: {
    before: { type: 'string', description: 'Message id; returns messages older than it. Omit to start from the newest.' },
    limit: { type: 'integer', minimum: 1, maximum: 20, description: 'How many messages, at most 20.' },
  },
};

export const referenceInstructions = `Reads the home-screen chat this ledger was created from (<reference_conversation> in <overview>), newest first in pages. Call it only when the excerpt lacks something the user refers to, such as plans or preferences discussed there. Page back with before = the oldest id you got. Read-only; it never shows messages from after the ledger was created.`;

const MAX_CHARS = 6000;

export function messageLines(messages: { id?: string; role: string; text: string }[], budget: number, withIds: boolean): { lines: string[]; complete: boolean } {
  const kept: string[] = [];
  let used = 0;
  for (const message of messages) {
    const line = `${withIds ? `[${message.id}] ` : ''}${message.role === 'user' ? 'user' : 'assistant'}: ${message.text}`;
    const cost = graphemeCount(line) + (kept.length ? 1 : 0);
    if (used + cost > budget) {
      if (!kept.length) {
        const graphemes = [...new Intl.Segmenter(undefined, { granularity: 'grapheme' }).segment(line)].map(s => s.segment);
        kept.push('…' + graphemes.slice(-(budget - 1)).join(''));
      }
      return { lines: kept.reverse(), complete: false };
    }
    kept.push(line);
    used += cost;
  }
  return { lines: kept.reverse(), complete: true };
}

export async function readReference(args: unknown, reader: LedgerReader, conversationId: string): Promise<ToolOutcome> {
  const input = (args ?? {}) as { before?: unknown; limit?: unknown };
  const before = typeof input.before === 'string' && input.before.trim() ? input.before.trim() : null;
  const limit = Number.isInteger(input.limit) ? Math.min(20, Math.max(1, input.limit as number)) : 20;
  const conversation = await reader.conversation(conversationId);
  const reference = conversation?.referenceConversationId as string | null | undefined;
  const until = conversation?.referenceUntil as string | null | undefined;
  if (reference == null || until == null) return { error: 'This ledger was not created from the home chat, so there is no conversation to look back at' };
  const messages = await reader.referenceMessages(reference, until, before, limit + 1);
  const page = messages.slice(0, limit);
  const { lines, complete } = messageLines(page, MAX_CHARS, true);
  const earlier = messages.length > limit || !complete;
  const oldest = complete ? page.at(-1)?.id : undefined;
  const attrs = earlier && oldest ? ` earlier_before="${esc(oldest)}"` : earlier ? ' earlier="true"' : '';
  return { text: `<reference_messages${attrs}>\n${esc(lines.join('\n')) || 'No messages.'}\n</reference_messages>` };
}
