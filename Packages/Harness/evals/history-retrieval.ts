import { runTurn } from '../src/turn.ts';
import { MemoryStore } from '../test/support/memoryStore.ts';
import { model, requireKey, save } from './support.ts';

const directory = process.argv[2];
if (!directory) throw new Error('Pass a new results directory');
const scenarios = [
  { kind: 'home', locale: 'zh-Hans', ask: '翻一下旧聊天里关于 Momiji 酒店押金的最后更正，读原话告诉我最终金额和是谁付的。', expected: '3200' },
  { kind: 'ledger', locale: 'ja', ask: '以前のMomijiホテルの保証金について、最後の訂正を原文で確認して、最終金額と支払った人を教えて。', expected: '3200' },
  { kind: 'trip', locale: 'en', ask: 'Read the original final correction about the Momiji hotel deposit. What was the final amount and who paid?', expected: '3200' },
] as const;
const results: unknown[] = [];
for (const [index, scenario] of scenarios.entries()) {
  const store = new MemoryStore('1');
  const now = Date.now();
  const original = 'Momiji hotel deposit. ' + 'We discussed the lobby, check-in, luggage and the room layout. '.repeat(12)
    + ' Final correction: the deposit was 3200 JPY, not 2400 JPY. Alice paid it; Bob did not pay.';
  const records = [
    { message_id: '100', role: 'user', text: 'Momiji hotel deposit: I think Bob paid 2400 JPY.', sent_at: '2026-10-01T10:00:00+09:00', source: 'text' },
    { message_id: '101', role: 'user', text: original, sent_at: '2026-10-01T11:00:00+09:00', source: 'text' },
  ];
  store.transcript.push(...records.map((r, i) => ({ id: r.message_id, sequence: i + 1, runId: null, source: null, message: { role: 'user', content: r.text, timestamp: now - 86400000 } })));
  store.sessions.push({ id: 'old-summary', configurationKey: 'old', systemPrompt: '', coveredSequence: 2, summary: 'Kyoto trip planning. The Momiji hotel and its deposit were discussed.' });
  const ledger = { id: '2', name: 'Kyoto', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
    startsOn: scenario.kind === 'trip' ? '2026-10-01' : null, endsOn: scenario.kind === 'trip' ? '2026-10-20' : null, timeZone: 'Asia/Tokyo' };
  const calls: { operation: string; arguments: unknown; result: unknown }[] = [];
  const reader = {
    ledger: async () => ledger, activeLedgers: async () => [ledger], profile: async () => ({ displayName: 'Alice' }),
    conversation: async () => ({ id: '1', scope: scenario.kind === 'home' ? 'home' : 'ledger', ledgerId: scenario.kind === 'home' ? null : '2', referenceConversationId: null, referenceUntil: null }),
    ledgerFacts: async () => ({ ledger, exchangeRates: [], participants: [{ id: '3', name: 'Alice', deletedAt: null }, { id: '4', name: 'Bob', deletedAt: null }], members: [{ actorId: '5', participantId: '3' }], places: [], expenses: [], transfers: [], plans: [] }),
    pendingReceiptIds: async () => [], receipt: async () => null, referenceMessages: async () => [], proposalCards: async () => [],
    chatHistory: async (_run: string, operation: 'search' | 'read', args: Record<string, unknown>) => {
      const result = operation === 'search'
        ? { matches: records.filter(r => (args.queries as string[]).some(q => q.toLowerCase().split(/\s+/u).every(term => r.text.toLowerCase().includes(term)))).reverse().map(r => ({ ...r, text: r.text.slice(0, 400), truncated: r.text.length > 400 })), has_more: false, next_cursor: null, coverage: { complete: true, scope: 'current' } }
        : { messages: records, previous_cursor: null, next_cursor: null, coverage: { complete: true, scope: 'current' } };
      calls.push({ operation, arguments: args, result });
      return result;
    },
  };
  const runId = String(200 + index);
  store.begin(runId, scenario.ask, String(300 + index), now);
  const request = { runId, conversationId: '1', scope: scenario.kind === 'home' ? { kind: 'home' as const, ledgerId: null, defaultTargetId: null } : { kind: 'ledger' as const, ledgerId: '2', defaultTargetId: null },
    model, apiKey: requireKey(), env: { now, locale: scenario.locale, timeZone: 'Asia/Tokyo', actorId: '5' }, recover: false };
  const host = { store, reader, fetch, emit: () => {}, cloudEnabled: true };
  const paused = await runTurn({ ...host, executionLocation: 'server' }, request).result;
  const result = paused.status === 'requires_execution_location'
    ? await runTurn({ ...host, executionLocation: 'client' }, { ...request, recover: true }).result : paused;
  const answer = store.transcript.filter(e => e.runId === runId && e.message.role === 'assistant').flatMap(e => e.message.content.filter((b: any) => b.type === 'text').map((b: any) => b.text)).join('\n');
  const passed = result.status === 'complete' && paused.status === 'requires_execution_location' && calls.some(c => c.operation === 'search') && calls.some(c => c.operation === 'read') && answer.includes(scenario.expected) && /Alice|アリス/.test(answer);
  results.push({ scenario, paused, result, calls, answer, passed });
  save(`${directory}/raw.json`, { date: new Date().toISOString(), model: model.id, results });
  console.log(`${scenario.kind}: ${passed ? 'PASS' : 'FAIL'} (${calls.map(c => c.operation).join(', ')})`);
}
