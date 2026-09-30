export class RawNumber {
  readonly source: string;
  constructor(source: string) {
    this.source = source;
  }
}

export function parseKeepingNumbers(text: string): unknown {
  return JSON.parse(text, (_key, value, context?: { source: string }) =>
    typeof value === 'number' && context ? new RawNumber(context.source) : value);
}

export function swiftJSON(value: unknown, indent = ''): string {
  const next = indent + '  ';
  if (value instanceof RawNumber) return value.source;
  if (Array.isArray(value)) {
    if (!value.length) return '[\n\n' + indent + ']';
    return '[\n' + value.map(item => next + swiftJSON(item, next)).join(',\n') + '\n' + indent + ']';
  }
  if (value && typeof value === 'object') {
    const keys = Object.keys(value).filter(key => (value as Record<string, unknown>)[key] !== undefined).sort();
    if (!keys.length) return '{\n\n' + indent + '}';
    return '{\n' + keys.map(key => `${next}${JSON.stringify(key)} : ${swiftJSON((value as Record<string, unknown>)[key], next)}`).join(',\n') + '\n' + indent + '}';
  }
  return JSON.stringify(value);
}
