// Shared by correct.ts and pick-terms.ts: the corrector's instructions and prompt, the dictionary term picker, and the
// guards that keep the recognized text when a correction goes too far.
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { distance, tokens } from './metrics.ts';

const here = dirname(fileURLToPath(import.meta.url));
// The multiple-choice corrector: the model only picks, per numbered span, the term the speaker meant or keeps it.
export const chooseInstructions = `You check a message that speech recognition wrote down. Some parts may be misheard names or terms. For each numbered part, decide what the speaker most likely said: pick the number of an option only when the sentence or the context makes it clearly the intended word; otherwise pick 0 to keep the part as written.`;

export const instructions = readFileSync(join(here, 'correct-instructions.txt'), 'utf8');

export interface Item { key: string; id: string; source: string; text: string; context: string[]; terms: string[] }

const latin = (text: string) => (text.match(/[A-Za-z][A-Za-z0-9.+#-]*/g) ?? []).map((word) => word.toLowerCase());
const squash = (text: string) => text.toLowerCase().replace(/[^a-z0-9\p{Script=Han}]/gu, '');
const similarity = (a: string, b: string) => 1 - distance([...a], [...b]) / Math.max(a.length, b.length, 1);

// Dictionary terms worth showing the corrector for this text: Latin terms close to a Latin word (or two adjacent
// words) of the text, Chinese terms sharing two characters in a row, and terms that occur in the earlier dictations.
export function pickTerms(text: string, context: string[], terms: string[], limit = 25): string[] {
  const words = latin(text);
  const windows = [...words, ...words.slice(1).map((word, index) => words[index] + word)];
  const han = text.replace(/[^\p{Script=Han}]/gu, '');
  const earlier = context.join('\n').toLowerCase();
  const scored = terms.map((term) => {
    const key = squash(term);
    let score = 0;
    if (/[a-z]/.test(key)) for (const window of windows) score = Math.max(score, similarity(key, window));
    const hanTerm = term.replace(/[^\p{Script=Han}]/gu, '');
    for (let index = 0; index + 2 <= hanTerm.length; index++) if (han.includes(hanTerm.slice(index, index + 2))) score = Math.max(score, 0.8);
    if (key.length >= 2 && earlier.includes(term.toLowerCase())) score = Math.max(score, 0.7);
    return { term, score };
  });
  return scored.filter((entry) => entry.score >= 0.5).sort((a, b) => b.score - a.score).slice(0, limit).map((entry) => entry.term);
}

export function prompt(item: Item): string {
  return [
    'Dictionary (the user\'s own terms; use the exact spelling when one was meant):',
    item.terms.length ? item.terms.join(', ') : '(none)',
    '',
    'Earlier messages:',
    item.context.length ? item.context.map((line) => '- ' + line.replace(/\s+/g, ' ')).join('\n') : '(none)',
    '',
    'Message to correct:',
    item.text,
  ].join('\n');
}

// Keep the recognized text when the corrector rewrote too much or changed a number.
export function guard(original: string, corrected: string | null): { text: string; kept: 'corrected' | 'unchanged' | 'reverted' } {
  if (!corrected?.trim()) return { text: original, kept: 'reverted' };
  const clean = corrected.trim().replace(/^["“「](.*)["”」]$/su, '$1');
  if (clean === original) return { text: original, kept: 'unchanged' };
  const before = tokens(original);
  const changed = distance(before, tokens(clean)) / Math.max(before.length, 1);
  const digits = (text: string) => (text.match(/\d+/g) ?? []).join(',');
  if (changed > 0.35 || digits(original) !== digits(clean)) return { text: original, kept: 'reverted' };
  return { text: clean, kept: 'corrected' };
}

