import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { JevCall } from '../src/jev.ts';
import { routeShare, type SharePage } from '../src/scenes/share/router.ts';

function jevFetch(answer: { choice?: string; confidence?: number }, log: Record<string, any>[] = []): typeof fetch {
  return (async (_url: string, init?: RequestInit) => {
    log.push(JSON.parse(String(init?.body)));
    return new Response(JSON.stringify({ model: 'jev-1.13.0', answers: { intent: { type: 'choice', ...answer } }, usage: { input_tokens: 120 } }));
  }) as typeof fetch;
}
const call = (fetch: typeof globalThis.fetch, tokens: number[] = []): JevCall =>
  ({ fetch, config: { apiKey: 'k', model: 'jev-latest', baseUrl: 'https://jev.invalid' }, onTokens: t => { tokens.push(t); } });

const page: SharePage = {
  url: 'https://booking.example-air.com/confirm/8KQ2TX',
  title: 'Booking confirmation · NH 920',
  type: 'website',
  text: 'Departure 18 Oct 18:30 Tokyo Haneda → Osaka Itami. Booking 8KQ2TX.',
  note: 'return flight',
  target: { kind: 'trip', name: 'Kyoto 5 days', dates: '2026-10-14 – 2026-10-18' },
};

test('routeShare asks one intent choice about the shared page and returns a confident answer', async () => {
  const log: Record<string, any>[] = [];
  const tokens: number[] = [];
  const intent = await routeShare(call(jevFetch({ choice: 'booking', confidence: 0.92 }, log), tokens), page, AbortSignal.timeout(1000));
  assert.equal(intent, 'booking');
  assert.equal(log.length, 1);
  assert.deepEqual(Object.keys(log[0].questions), ['intent']);
  assert.equal(log[0].questions.intent.type, 'choice');
  assert.deepEqual(Object.keys(log[0].questions.intent.criteria).sort(), ['booking', 'expense', 'other', 'place']);
  assert.match(log[0].state, /Shared link: https:\/\/booking\.example-air\.com\/confirm\/8KQ2TX/);
  assert.match(log[0].state, /Page title: Booking confirmation · NH 920/);
  assert.match(log[0].state, /User note: return flight/);
  assert.match(log[0].state, /Target: trip "Kyoto 5 days" \(2026-10-14 – 2026-10-18\)/);
  assert.deepEqual(tokens, [120]);
});

test('routeShare falls back to other below the confidence bar', async () => {
  assert.equal(await routeShare(call(jevFetch({ choice: 'place', confidence: 0.5 })), page, AbortSignal.timeout(1000)), 'other');
});

test('routeShare treats an unknown choice as other', async () => {
  assert.equal(await routeShare(call(jevFetch({ choice: 'flight', confidence: 0.99 })), page, AbortSignal.timeout(1000)), 'other');
});

test('routeShare trims long page text and describes a plain ledger target', async () => {
  const log: Record<string, any>[] = [];
  await routeShare(call(jevFetch({ choice: 'expense', confidence: 0.9 }, log)),
    { ...page, text: 'x'.repeat(5000), note: '', target: { kind: 'ledger', name: 'Everyday' } }, AbortSignal.timeout(1000));
  const text = /Page text: (x+)/.exec(log[0].state)?.[1] ?? '';
  assert.equal(text.length, 1500);
  assert.match(log[0].state, /Target: ledger "Everyday"/);
  assert.doesNotMatch(log[0].state, /User note/);
});
