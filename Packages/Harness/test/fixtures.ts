import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

export const nodeLocales = (process.env.PARITY_LOCALES ?? 'en-US').split(',');

export function fixture(locale: string, name: string): Record<string, any> {
  return JSON.parse(readFileSync(resolve(import.meta.dirname, `../fixtures/${locale}/${name}.json`), 'utf8'));
}
