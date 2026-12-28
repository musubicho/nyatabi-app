// Writes the share-intent and outdoor cases for the on-device probe from the Jev evals, so both sides grade the same inputs.
import { readFileSync, writeFileSync } from 'node:fs';
import { shareState } from '../../src/scenes/share/router.ts';

const here = new URL('.', import.meta.url);
const slice = (file: string, start: string, end: string) => {
  const text = readFileSync(new URL(file, here), 'utf8');
  const from = text.indexOf(start) + start.length;
  return text.slice(from, text.indexOf(end, from));
};

const trip = { kind: 'trip' as const, name: 'Kyoto 5 days', dates: '2026-10-14 – 2026-10-18' };
const daily = { kind: 'ledger' as const, name: 'Everyday' };
const shares = new Function('trip', 'daily', `return [${slice('../share-intent.ts', 'const cases: Case[] = [', '\n];')}];`)(trip, daily);
writeFileSync(new URL('cases/share-intent.json', here), JSON.stringify(shares.map((c: any) => {
  const page = { ...c.page, note: c.note ?? '', target: c.target ?? (c.id.startsWith('expense') ? daily : trip) };
  return { id: c.id, expect: c.expect, input: shareState(page), page };
}), null, 1) + '\n');

const plans = new Function(`return [${slice('../outdoor-plans.ts', 'const SAMPLES: Sample[] = [', '\n];')}];`)();
writeFileSync(new URL('cases/outdoor.json', here), JSON.stringify(plans.map((p: any) => ({
  id: p.title, expect: p.outdoor ? 'outdoor' : 'indoor', input: `${p.title} (${p.kind}${p.place ? `, at ${p.place}` : ''})`,
})), null, 1) + '\n');
console.log(`share ${shares.length}, outdoor ${plans.length}`);
