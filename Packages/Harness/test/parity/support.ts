export type Fixture = Record<string, any>;

export class Mismatch {
  readonly failures: string[] = [];
  equal(label: string, actual: unknown, expected: unknown): void {
    const a = typeof actual === 'string' ? actual : JSON.stringify(actual);
    const e = typeof expected === 'string' ? expected : JSON.stringify(expected);
    if (a === e) return;
    let index = 0;
    while (index < a.length && a[index] === e[index]) index++;
    this.failures.push(`${label}: differs at ${index}\n  actual:   …${a.slice(Math.max(0, index - 40), index + 80)}\n  expected: …${e.slice(Math.max(0, index - 40), index + 80)}`);
  }
}
