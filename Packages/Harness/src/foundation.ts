const ZS = '                　';
const SETS = {
  whitespaces: new Set([...ZS, '\t']),
  whitespacesAndNewlines: new Set([...ZS, '\t', '\n', '\u000b', '\f', '\r', '\u0085', ' ', ' ']),
};

export function trimSwift(text: string, set: keyof typeof SETS): string {
  const chars = [...text];
  let start = 0;
  let end = chars.length;
  while (start < end && SETS[set].has(chars[start])) start++;
  while (end > start && SETS[set].has(chars[end - 1])) end--;
  return chars.slice(start, end).join('');
}

const segmenter = new Intl.Segmenter(undefined, { granularity: 'grapheme' });

export function graphemeCount(text: string): number {
  let count = 0;
  for (const _ of segmenter.segment(text)) count++;
  return count;
}

export function caseInsensitiveEqual(a: string, b: string): boolean {
  return a.toLowerCase() === b.toLowerCase() || a.toUpperCase() === b.toUpperCase();
}

type Weight = [number, number | string];

function weights(key: string): { primary: Weight[]; accents: string; cases: string } {
  const primary: Weight[] = [];
  let accents = '';
  let cases = '';
  const chars = [...key];
  for (let index = 0; index < chars.length; index++) {
    const char = chars[index];
    if (/[0-9]/.test(char)) {
      let digits = char;
      while (index + 1 < chars.length && /[0-9]/.test(chars[index + 1])) digits += chars[++index];
      primary.push([1, digits.replace(/^0+(?=\d)/, '').padStart(40, '0')]);
      continue;
    }
    const base = char.normalize('NFD').replace(/\p{M}/gu, '');
    if (/^\p{Script=Latin}$/u.test(base) && /\p{L}/u.test(base)) {
      primary.push([2, base.toLowerCase()]);
      accents += base === char ? '0' : '1';
      cases += char === char.toLowerCase() ? '0' : '1';
    } else if (/\p{L}/u.test(char)) {
      primary.push([3, char.codePointAt(0)!]);
    } else {
      primary.push([0, char.codePointAt(0)!]);
    }
  }
  return { primary, accents, cases };
}

export function compareKeys(a: string, b: string): number {
  const x = weights(a);
  const y = weights(b);
  for (let index = 0; index < Math.min(x.primary.length, y.primary.length); index++) {
    const [xc, xv] = x.primary[index];
    const [yc, yv] = y.primary[index];
    if (xc !== yc) return xc - yc;
    if (xv !== yv) return xv < yv ? -1 : 1;
  }
  if (x.primary.length !== y.primary.length) return x.primary.length - y.primary.length;
  if (x.accents !== y.accents) return x.accents < y.accents ? -1 : 1;
  if (x.cases !== y.cases) return x.cases < y.cases ? -1 : 1;
  return a < b ? -1 : a > b ? 1 : 0;
}

function escape(text: string): string {
  let out = '"';
  for (const char of text) {
    const code = char.codePointAt(0)!;
    if (char === '"') out += '\\"';
    else if (char === '\\') out += '\\\\';
    else if (char === '/') out += '\\/';
    else if (char === '\n') out += '\\n';
    else if (char === '\t') out += '\\t';
    else if (char === '\r') out += '\\r';
    else if (char === '\b') out += '\\b';
    else if (char === '\f') out += '\\f';
    else if (code < 0x20) out += '\\u' + code.toString(16).padStart(4, '0');
    else out += char;
  }
  return out + '"';
}

function double(value: number): string {
  if (Number.isInteger(value) && Math.abs(value) < 1e17) return String(value);
  const [mantissa, exponentText] = value.toExponential(16).split('e');
  const exponent = Number(exponentText);
  const strip = (text: string) => (text.includes('.') ? text.replace(/0+$/, '').replace(/\.$/, '') : text);
  if (exponent < -4 || exponent >= 17) {
    const sign = exponent < 0 ? '-' : '+';
    return `${strip(mantissa)}e${sign}${String(Math.abs(exponent)).padStart(2, '0')}`;
  }
  return strip(value.toFixed(Math.max(0, 16 - exponent)));
}

export function foundationJSON(value: unknown, options: { sortedKeys?: boolean } = {}): string {
  const sorted = options.sortedKeys ?? true;
  const encode = (item: unknown): string => {
    if (item === null || item === undefined) return 'null';
    if (typeof item === 'string') return escape(item);
    if (typeof item === 'bigint') return item.toString();
    if (typeof item === 'number') return double(item);
    if (typeof item === 'boolean') return item ? 'true' : 'false';
    if (Array.isArray(item)) return `[${item.map(encode).join(',')}]`;
    const entries = Object.entries(item as Record<string, unknown>).filter(([, v]) => v !== undefined);
    if (sorted) entries.sort(([a], [b]) => compareKeys(a, b));
    return `{${entries.map(([k, v]) => `${escape(k)}:${encode(v)}`).join(',')}}`;
  };
  return encode(value);
}
