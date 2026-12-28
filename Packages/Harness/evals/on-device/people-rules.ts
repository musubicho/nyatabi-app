// Who paid and who shares, by rules over the known member names instead of the model (compare with quick-entry's payer and consumers).
// Usage: node evals/on-device/people-rules.ts
import { readFileSync } from 'node:fs';

type Case = { text: string; payer: string; consumers: string[] | null };
const members = ['小明', '小林', 'Alice'];
const everyone = ['me', ...members];

export function people(text: string, names = members) {
  const escaped = (name: string) => name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const payerName = names.find(n => new RegExp(`${escaped(n)}\\s*(付的|付|先垫的|先垫|垫的|买的|请的|请客|paid)|paid by ${escaped(n)}|${escaped(n)}が払`, 'i').test(text));
  let rest = text;
  if (payerName) rest = rest.replace(new RegExp(`${escaped(payerName)}\\s*(付的|付|先垫的|先垫|垫的|买的|请的|请客|paid)|paid by ${escaped(payerName)}`, 'i'), '');
  let consumers: string[] | null = null;
  if (/大家|全员|everyone|all of us|みんな/i.test(rest)) consumers = everyone;
  else if (/我自己|只有我|myself|自分だけ/i.test(rest)) consumers = ['me'];
  else {
    const named = names.filter(n => new RegExp(escaped(n), 'i').test(rest));
    if (named.length) {
      const withMe = /我和|和我|我跟|with |と/i.test(rest) && !new RegExp(`^\\s*${named.map(escaped).join('|')}\\s*和`).test(rest.replace(/^[^\\s]*\\s+[\\d.,]+\\s*/, ''));
      consumers = withMe || /我/.test(rest) ? ['me', ...named] : named;
    }
  }
  return { payer: payerName ?? 'me', consumers };
}

if (import.meta.main) {
  const cases: Case[] = JSON.parse(readFileSync(new URL('cases/quick-entry.json', import.meta.url), 'utf8'));
  let payerOk = 0, consumersOk = 0;
  for (const c of cases) {
    const got = people(c.text);
    const p = got.payer === c.payer;
    const s = new Set(got.consumers ?? everyone), e = new Set(c.consumers ?? everyone);
    const k = s.size === e.size && [...s].every(x => e.has(x));
    payerOk += +p; consumersOk += +k;
    if (!p || !k) console.log(`✗ ${c.text} → payer ${got.payer} consumers ${got.consumers?.join(',') ?? 'everyone'}`);
  }
  console.log(`payer ${payerOk}/${cases.length}, consumers ${consumersOk}/${cases.length}`);
}
