import { inputObject, invalid, ReadToolError, readResult } from './support/readResult.ts';
import type { SceneTool } from './support/sceneTool.ts';

type Rational = { n: bigint; d: bigint };
const MAX_DIGITS = 2048;
const abs = (n: bigint) => n < 0n ? -n : n;

function limit(): never {
  throw new ReadToolError('calculation_limit_exceeded', 'The calculation exceeds the expression or integer size limit.');
}

function rational(n: bigint, d: bigint): Rational {
  if (d === 0n) throw new ReadToolError('division_by_zero', 'Division by zero.');
  if (abs(n).toString().length > MAX_DIGITS || abs(d).toString().length > MAX_DIGITS) limit();
  if (d < 0n) { n = -n; d = -d; }
  let a = abs(n), b = d;
  while (b !== 0n) [a, b] = [b, a % b];
  return { n: n / a, d: d / a };
}

function multiply(a: bigint, b: bigint): bigint {
  if (abs(a).toString().length + abs(b).toString().length > MAX_DIGITS) limit();
  return a * b;
}

class Parser {
  private at = 0;
  private nodes = 0;
  private readonly source: string;

  constructor(source: string) { this.source = source; }

  parse(): Rational {
    const value = this.expression(0);
    this.space();
    if (this.at !== this.source.length) this.fail();
    return value;
  }

  private space() { while (/\s/.test(this.source[this.at] ?? '') && this.at < this.source.length) this.at++; }
  private peek() { this.space(); return this.source[this.at] ?? ''; }
  private node() { if (++this.nodes > 256) limit(); }
  private fail(): never {
    throw new ReadToolError('invalid_expression', 'Use decimal numbers, + - * / and parentheses only; multiplication must be explicit.', this.at);
  }

  private expression(depth: number): Rational {
    let value = this.term(depth);
    while (this.peek() === '+' || this.peek() === '-') {
      const op = this.source[this.at++];
      this.node();
      const right = this.term(depth);
      const leftN = multiply(value.n, right.d), rightN = multiply(right.n, value.d);
      value = rational(op === '+' ? leftN + rightN : leftN - rightN, multiply(value.d, right.d));
    }
    return value;
  }

  private term(depth: number): Rational {
    let value = this.atom(depth);
    while (this.peek() === '*' || this.peek() === '/') {
      const op = this.source[this.at++];
      this.node();
      const right = this.atom(depth);
      if (op === '/' && right.n === 0n) throw new ReadToolError('division_by_zero', 'Division by zero.', this.at);
      value = op === '*'
        ? rational(multiply(value.n, right.n), multiply(value.d, right.d))
        : rational(multiply(value.n, right.d), multiply(value.d, right.n));
    }
    return value;
  }

  private atom(depth: number): Rational {
    if (depth > 32) limit();
    const token = this.peek();
    this.node();
    if (token === '+' || token === '-') {
      this.at++;
      const value = this.atom(depth + 1);
      return token === '-' ? { n: -value.n, d: value.d } : value;
    }
    if (token === '(') {
      this.at++;
      const value = this.expression(depth + 1);
      if (this.peek() !== ')') this.fail();
      this.at++;
      return value;
    }
    const number = /^[0-9]+(?:\.[0-9]+)?/.exec(this.source.slice(this.at))?.[0];
    if (!number) this.fail();
    const digits = number.replace('.', '');
    if (digits.length > 100) limit();
    this.at += number.length;
    return rational(BigInt(digits), 10n ** BigInt(number.split('.')[1]?.length ?? 0));
  }
}

export function calculate(args: unknown) {
  const input = inputObject(args, ['expression', 'decimal_places']);
  if (typeof input.expression !== 'string' || !input.expression.trim()) invalid('expression must be a non-empty string.');
  if (input.expression.length > 2048) limit();
  const places = input.decimal_places === undefined ? 6 : input.decimal_places;
  if (typeof places !== 'number' || !Number.isInteger(places) || places < 0 || places > 12) invalid('decimal_places must be an integer from 0 to 12.');
  const { n, d } = new Parser(input.expression).parse();
  const scaled = abs(n) * 10n ** BigInt(places);
  let minor = scaled / d;
  const remainder = scaled % d;
  if (remainder * 2n >= d) minor++;
  const digits = minor.toString().padStart(places + 1, '0');
  const decimal = places ? `${digits.slice(0, -places)}.${digits.slice(-places)}` : digits;
  return {
    value: n < 0n && minor !== 0n ? `-${decimal}` : decimal,
    exact_fraction: { numerator: n.toString(), denominator: d.toString() },
    decimal_places: places,
    rounding: 'half_away_from_zero',
    rounded: remainder !== 0n,
  };
}

export const calculateTool: SceneTool = {
  readOnly: true,
  definition: {
    name: 'calculate',
    execution: 'either',
    label: 'Calculate',
    description: 'Evaluate a decimal arithmetic expression with exact final rounding.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['expression'],
      properties: {
        expression: { type: 'string', minLength: 1, maxLength: 2048, description: 'Arithmetic using decimal numbers, + - * / and parentheses, e.g. (10000 - 6328.50) / 3.' },
        decimal_places: { type: 'integer', minimum: 0, maximum: 12, description: 'Final decimal places; default 6. Use currency precision for money.' },
      },
    },
    instructions: 'For calculations supporting a trip or shared-expense task, answer simple arithmetic directly. Use calculate for complex decimal calculations, precise rounding or explicit tool verification within that scope. Combine the calculation into one expression. Use recorded totals and shares as given. Rounding is half away from zero.',
  },
  run: args => readResult(() => calculate(args)),
};
