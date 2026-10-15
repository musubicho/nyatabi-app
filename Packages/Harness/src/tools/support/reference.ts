import { esc } from '../../context/tags.ts';
import { graphemeCount } from '../../foundation.ts';

export const READ_TOOLS = new Set(['search_chat_history', 'read_chat_history', 'get_current_location', 'query_expenses', 'get_expense', 'calculate']);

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
