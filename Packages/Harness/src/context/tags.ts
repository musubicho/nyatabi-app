import { formatISO8601 } from '../format.ts';
import type { ContentBlock, Env, ModelMessage } from '../ports.ts';
import { glossary } from '../prompts/glossary.ts';

const WEEKDAY = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

export function esc(text: string): string {
  return text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

export function attr(text: string): string {
  return esc(text).replace(/"/g, '&quot;');
}

export function element(tag: string, body: string, attributes: Record<string, string | null | undefined> = {}): string {
  const attrs = Object.entries(attributes).filter(([, value]) => value != null).map(([key, value]) => ` ${key}="${attr(value!)}"`).join('');
  return `<${tag}${attrs}>\n${body}\n</${tag}>`;
}

export function localTime(ms: number, timeZone: string): string {
  const iso = formatISO8601(ms, timeZone);
  const date = iso.slice(0, 10);
  const offset = iso.slice(19) === 'Z' ? '+00:00' : iso.slice(19);
  return `${date} ${WEEKDAY[new Date(`${date}T00:00:00Z`).getUTCDay()]} ${iso.slice(11, 16)} ${offset}`;
}

export function userContext(env: Pick<Env, 'locale' | 'timeZone'>, aboutUser: string[] = []): string {
  const about = aboutUser.length ? `\n<about_user>\n${aboutUser.join('\n')}\n</about_user>` : '';
  const terms = glossary(env.locale);
  const words = terms ? `\n<glossary>\n${esc(terms)}\n</glossary>` : '';
  return `<user_context>\n<response_language>${esc(env.locale)}</response_language>${words}\n<timezone>${esc(env.timeZone)}</timezone>${about}\n</user_context>`;
}

export function withSentAt(message: ModelMessage, timeZone: string): ModelMessage {
  if (message.role !== 'user' || typeof message.timestamp !== 'number') return message;
  const stamp = `<sent_at>${localTime(message.timestamp, timeZone)}</sent_at>`;
  const content = message.content as string | ContentBlock[];
  if (typeof content === 'string') return { ...message, content: `${stamp}\n${content}` };
  const [first, ...rest] = content;
  if (first?.type === 'text') return { ...message, content: [{ type: 'text', text: `${stamp}\n${first.text}` }, ...rest] };
  return { ...message, content: [{ type: 'text', text: stamp }, ...content] };
}
