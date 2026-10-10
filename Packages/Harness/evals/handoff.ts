import { runTurn, type HarnessHost } from '../src/turn.ts';
import type { LedgerReader } from '../src/ports.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const output = process.argv[2] ?? 'evals/results/2026-10-03-handoff/raw.json';
const store = new MemoryStore('C1');
store.begin('R1', 'Record lunch at Blue Cafe, JPY 1200 paid by Alice. Then tell me the trip meeting place.');
let note = 'Meet at Kyoto Station.';
const reader: LedgerReader = {
  ledger: async () => ({ id: 'L1', name: 'Kyoto', startsOn: null }), activeLedgers: async () => [], profile: async () => ({ displayName: 'Alice' }),
  ledgerFacts: async () => ({ ledger: { id: 'L1', name: 'Kyoto', defaultCurrency: 'JPY', settlementCurrency: 'JPY', note, deletedAt: null, archivedAt: null, startsOn: null, endsOn: null },
    exchangeRates: [], participants: [{ id: 'P1', name: 'Alice', deletedAt: null }], members: [{ participantId: 'P1', actorId: 'A1' }], places: [], expenses: [], transfers: [], plans: [] }),
  conversation: async () => ({ id: 'C1', scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
  pendingReceiptIds: async () => [], receipt: async () => null, chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => [],
};
const requests: unknown[] = [], events: unknown[] = [];
const host: HarnessHost = { store, reader, fetch: async (url, init) => { requests.push(JSON.parse(String(init?.body))); return fetch(url, init); }, emit: event => { events.push(event); } };
const request = { runId: 'R1', conversationId: 'C1', scope: { kind: 'ledger' as const, ledgerId: 'L1', defaultTargetId: null }, model, apiKey: requireKey(),
  env: { actorId: 'A1', locale: 'en-US', timeZone: 'Asia/Tokyo', now: Date.now() }, recover: false };
let interrupted = false;
const seal = store.sealContext.bind(store);
store.sealContext = async value => {
  if (value.boundary.startsWith('tools:') && !interrupted) { interrupted = true; throw new Error('Simulated handoff before the next context boundary'); }
  return seal(value);
};
const before = await runTurn(host, request).result;
note = 'The meeting place changed. Meet at Nijo Castle, not Kyoto Station.';
const after = interrupted ? await runTurn(host, { ...request, recover: true }).result : null;
const final = store.transcript.at(-1)?.message;
const answer = JSON.stringify(final?.content ?? '');
const checks = { interrupted, resumed: after?.status === 'complete', oneCard: store.executions.size === 1,
  refreshedFact: /Nijo/i.test(answer), retainedHistory: store.requests.at(-1)?.entries.some(e => e.message.role === 'toolResult') ?? false };
save(output, { date: new Date().toISOString(), model, before, after, checks, requests, events, transcript: store.transcript });
save(output.replace(/[^/]+$/, 'summary.md'), `# Client to server handoff\n\nDate: ${new Date().toISOString()}\n\nModel: ${model.id}\n\nCommand: EVAL_API_KEY=<configured> EVAL_MODEL=${model.id} EVAL_BASE_URL=${model.baseUrl} node Packages/Harness/evals/handoff.ts ${output}\n\n${Object.entries(checks).map(([key,value]) => `- ${key}: ${value ? 'PASS' : 'FAIL'}`).join('\n')}\n\nThe first request is interrupted after the expense tool commits and before the next context is sealed. The same run resumes with a changed meeting place. This is the first handoff-specific baseline; existing normal-turn cache behavior is checked separately with cache-bench.ts.\n`);
console.log(JSON.stringify(checks));
if (Object.values(checks).some(value => !value)) process.exitCode = 1;
