import { transform } from 'sucrase';

/** The most TSX a card's source may hold. */
export const CARD_SOURCE_LIMIT = 8000;

export class CardCompileError extends Error {}

/**
 * Compiles a card's TSX into a program: a function expression taking the card runtime's h, Fragment and hooks, returning the
 * source's default export. Types are stripped and JSX becomes h(type, props, ...children) calls. The program loads nothing: an
 * import or require is refused, so the card can only use what the runtime passes in.
 */
export function compileCard(source: string): string {
  if (source.length > CARD_SOURCE_LIMIT) throw new CardCompileError(`A card's source can be at most ${CARD_SOURCE_LIMIT} characters; it has ${source.length}.`);
  // An import statement, not a line of the card's text that starts with the word.
  if (/^\s*import\s+(?:[\w$]+\s*(?:,|\s+from\b)|\{|\*|['"])/m.test(source)) throw new CardCompileError('A card cannot import anything: the components and hooks are already in scope.');
  let code: string;
  try {
    code = transform(source, {
      transforms: ['typescript', 'jsx', 'imports'],
      jsxPragma: 'h',
      jsxFragmentPragma: 'Fragment',
      production: true,
      disableESTransforms: true,
    }).code;
  } catch (error) {
    throw new CardCompileError(`TSX error: ${(error as Error).message}`);
  }
  if (/\brequire\s*\(\s*['"`]/.test(code)) throw new CardCompileError('A card cannot use require: the components and hooks are already in scope.');
  if (!/\bexports\.default\s*=/.test(code)) throw new CardCompileError('A card needs export default function Body({ data }) { return (…) }.');
  return `(function (h, Fragment, useState, useMemo, useSetting) {\nconst exports = {};\n${code}\nreturn exports.default;\n})`;
}

type Frame =
  | { kind: 'js'; closer: ')' | '}' | ']'; start: number }
  | { kind: 'tmpl'; start: number }
  | { kind: 'expr'; start: number }
  | { kind: 'tag'; name: string; start: number }
  | { kind: 'element'; name: string; start: number }
  | { kind: 'close'; start: number };

const OPENERS: Record<string, ')' | '}' | ']'> = { '(': ')', '{': '}', '[': ']' };
const isNameStart = (char: string | undefined) => !!char && /[A-Za-z]/.test(char);

// Whether a "<" at i in JavaScript starts JSX: it follows an operator, an opening bracket or return, not a value (a < b, f<T>()).
function startsJSX(source: string, i: number): boolean {
  const next = source[i + 1];
  if (next !== '>' && !isNameStart(next)) return false;
  let j = i - 1;
  while (j >= 0 && /\s/.test(source[j])) j--;
  if (j < 0) return true;
  if ('(,=?:{[&|>;!'.includes(source[j])) return true;
  return /\breturn$/.test(source.slice(Math.max(0, j - 5), j + 1));
}

// Skips a quoted string from its opening quote; returns the index after it, or -1 when the source ends inside it.
function skipString(source: string, i: number): number {
  const quote = source[i];
  for (let j = i + 1; j < source.length; j++) {
    if (source[j] === '\\') { j++; continue; }
    if (source[j] === quote) return j + 1;
    if (source[j] === '\n' && quote !== '`') return j + 1;
  }
  return -1;
}

/**
 * Closes a card source the model is still writing, so a draft can render: a tag, closing tag or {expression} cut off at the end is
 * dropped, then every open element, expression and bracket gets its closer, innermost first. Text cut mid-way stays as written.
 * The result may still fail to compile (a statement cut before the JSX starts); the caller keeps its last good draft then.
 */
export function closePartial(source: string): string {
  const stack: Frame[] = [];
  let cut = source.length;
  const top = () => stack[stack.length - 1];
  let i = 0;
  scan: while (i < source.length) {
    const frame = top();
    const char = source[i];
    const context = !frame || frame.kind === 'js' || frame.kind === 'expr' ? 'js' : frame.kind;
    switch (context) {
      case 'js': {
        if (char === '/' && source[i + 1] === '/') { const end = source.indexOf('\n', i); i = end < 0 ? source.length : end + 1; continue; }
        if (char === '/' && source[i + 1] === '*') { const end = source.indexOf('*/', i + 2); i = end < 0 ? source.length : end + 2; continue; }
        if (char === '"' || char === "'") { const end = skipString(source, i); if (end < 0) { cut = i; break scan; } i = end; continue; }
        if (char === '`') { stack.push({ kind: 'tmpl', start: i }); i++; continue; }
        if (char in OPENERS) { stack.push({ kind: 'js', closer: OPENERS[char], start: i }); i++; continue; }
        if (char === ')' || char === ']' || char === '}') {
          if (frame?.kind === 'expr' && char === '}') stack.pop();
          else if (frame?.kind === 'js' && frame.closer === char) stack.pop();
          i++;
          continue;
        }
        if (char === '<' && startsJSX(source, i)) {
          if (source[i + 1] === '>') { stack.push({ kind: 'element', name: '', start: i }); i += 2; continue; }
          const name = /^[A-Za-z][\w.]*/.exec(source.slice(i + 1))![0];
          stack.push({ kind: 'tag', name, start: i });
          i += 1 + name.length;
          continue;
        }
        i++;
        continue;
      }
      case 'tmpl': {
        if (char === '\\') { i += 2; continue; }
        if (char === '`') { stack.pop(); i++; continue; }
        if (char === '$' && source[i + 1] === '{') { stack.push({ kind: 'js', closer: '}', start: i }); i += 2; continue; }
        i++;
        continue;
      }
      case 'tag': {
        if (char === '"' || char === "'") { const end = skipString(source, i); if (end < 0) break scan; i = end; continue; }
        if (char === '{') { stack.push({ kind: 'expr', start: i }); i++; continue; }
        if (char === '/' && source[i + 1] === '>') { stack.pop(); i += 2; continue; }
        if (char === '>') { const tag = stack.pop() as Frame & { name: string }; stack.push({ kind: 'element', name: tag.name, start: tag.start }); i++; continue; }
        i++;
        continue;
      }
      case 'element': {
        if (char === '{') { stack.push({ kind: 'expr', start: i }); i++; continue; }
        if (char === '<' && source[i + 1] === '/') { stack.push({ kind: 'close', start: i }); i += 2; continue; }
        if (char === '<' && source[i + 1] === '>') { stack.push({ kind: 'element', name: '', start: i }); i += 2; continue; }
        if (char === '<' && isNameStart(source[i + 1])) {
          const name = /^[A-Za-z][\w.]*/.exec(source.slice(i + 1))![0];
          stack.push({ kind: 'tag', name, start: i });
          i += 1 + name.length;
          continue;
        }
        i++;
        continue;
      }
      case 'close': {
        if (char === '>') { stack.pop(); if (top()?.kind === 'element') stack.pop(); }
        i++;
        continue;
      }
    }
  }
  // Drop what cannot be closed: a tag or closing tag being written, and anything opened inside the innermost element since.
  const innermost = stack.map(frame => frame.kind).lastIndexOf('element');
  if (innermost >= 0 && innermost < stack.length - 1) {
    cut = Math.min(cut, stack[innermost + 1].start);
    stack.length = innermost + 1;
  } else if (innermost < 0) {
    const open = stack.findIndex(frame => frame.kind === 'tag' || frame.kind === 'close');
    if (open >= 0) { cut = Math.min(cut, stack[open].start); stack.length = open; }
  }
  const closers = stack.reverse().map(frame => {
    switch (frame.kind) {
      case 'element': return `</${frame.name}>`;
      case 'expr': return '}';
      case 'js': return frame.closer;
      case 'tmpl': return '`';
      default: return '';
    }
  });
  return source.slice(0, cut) + closers.join('');
}
