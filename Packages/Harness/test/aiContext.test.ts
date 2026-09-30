import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { ModelConfig } from '../src/configuration.ts';
import { clockMiddleware, ledgerMiddleware } from '../src/context/middlewares.ts';
import type { Contribution, HarnessStore, LedgerReader, MemoryCandidate, MemoryJob, ProposalCard, Row } from '../src/ports.ts';
import { extractMemories, type HarnessHost } from '../src/turn.ts';

const ledger: Row = {
  id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo',
};
const tokyo = (iso: string) => Date.parse(`${iso}+09:00`);
const env = (now: number, timeZone = 'Asia/Tokyo') => ({ now, locale: 'en-US', timeZone, actorId: 'A1' });
const ledgerScope = { kind: 'ledger' as const, ledgerId: 'L1', defaultTargetId: null };
const homeScope = { kind: 'home' as const, ledgerId: null, defaultTargetId: null };

function reader(cards: ProposalCard[] = []): LedgerReader {
  return {
    ledgerFacts: async () => ({
      ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }], members: [{ participantId: 'U1', actorId: 'A1' }],
      places: [], expenses: [], transfers: [], plans: [],
    }),
    activeLedgers: async () => [ledger], ledger: async () => ledger, profile: async () => null,
    conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
    pendingReceiptIds: async () => [], receipt: async () => null, referenceMessages: async () => [], proposalCards: async () => cards,
  };
}

const assembly = (previous: Contribution[], isNewSession: boolean, isAfterTools = false) => ({
  sessionId: 'S1', isNewSession, isAfterTools, conversationId: 'C1', userMessageId: 'M1', previousContributions: previous,
});
const text = (contribution: Contribution) => (contribution.content[0] as { text: string }).text;

test('every turn tells the model the current time and where the trip stands', async () => {
  const at = (iso: string, runId: string) => clockMiddleware(reader(), env(tokyo(iso)), ledgerScope, runId);
  const first = await at('2027-01-10T09:12:30', 'R1').collect(assembly([], true));
  assert.deepEqual(first.map(c => [c.source, c.placement]), [['harness.clock', 'sessionStart']]);
  assert.equal(text(first[0]), '现在：2027-01-10 周日 09:12（Asia/Tokyo）；旅行第 3 天（共 5 天）');

  assert.deepEqual(await at('2027-01-10T09:12:50', 'R2').collect(assembly(first, false)), []);

  const later = await at('2027-01-11T20:05:00', 'R3').collect(assembly(first, false));
  assert.deepEqual(later.map(c => [c.source, c.placement]), [['harness.clock', 'beforeCurrentUserMessage']]);
  assert.equal(text(later[0]), '现在：2027-01-11 周一 20:05（Asia/Tokyo）；旅行第 4 天（共 5 天）');

  assert.deepEqual(await at('2027-01-11T20:09:00', 'R3').collect(assembly(later, false, true)), []);
});

test('the home chat clock has no trip phase and the overview no longer carries the day', async () => {
  const home = await clockMiddleware(reader(), env(Date.parse('2026-09-30T03:00:00Z'), 'Asia/Shanghai'), homeScope, 'R1').collect(assembly([], true));
  assert.equal(text(home[0]), '现在：2026-09-30 周三 11:00（Asia/Shanghai）');
  const sections = await ledgerMiddleware(reader(), env(tokyo('2027-01-10T09:12:00')), ledgerScope, 'R1').collect(assembly([], true));
  assert.doesNotMatch(text(sections.find(c => c.source === 'ledger-state:overview')!), /现在/);
});

test('cards are listed as one-line summaries, not their payloads', async () => {
  const cards: ProposalCard[] = [
    { id: 'K1', kind: 'proposal', targetLedgerName: null, state: 'accepted',
      payload: JSON.stringify({ merchant: '一兰拉面', amount: '2980', currency: 'JPY', payer: '小明', items: [{ name: '拉面', amount: '2980' }] }) },
    { id: 'K2', kind: 'repayment', targetLedgerName: null, state: 'pending', payload: JSON.stringify({ from: '小周', to: '小明', amount: '5000', currency: 'JPY' }) },
    { id: 'K3', kind: 'planProposal', targetLedgerName: null, state: 'dismissed',
      payload: JSON.stringify({ plans: [{ kind: 'sight', title: '美ら海水族馆', note: '最后入馆 17:30' }, { kind: 'sight', title: '古宇利岛' }] }) },
    { id: 'K4', kind: 'ledgerProposal', targetLedgerName: '冲绳 2027', state: 'accepted',
      payload: JSON.stringify({ name: '冲绳 2027', currency: 'JPY', members: ['小周'], startsOn: '2027-01-08', endsOn: '2027-01-12' }) },
    { id: 'K5', kind: 'proposal', targetLedgerName: null, state: null, payload: null },
  ];
  const sections = await ledgerMiddleware(reader(cards), env(tokyo('2027-01-10T09:12:00')), ledgerScope, 'R1').collect(assembly([], true));
  assert.equal(text(sections.find(c => c.source === 'ledger-state:cards')!), [
    '本对话的卡片：',
    '- 卡片 K1（记账，已确认）：一兰拉面 2980 JPY',
    '- 卡片 K2（还款，待确认）：小周 → 小明 5000 JPY',
    '- 卡片 K3（行程，已忽略）：美ら海水族馆、古宇利岛',
    '- 卡片 K4（新建账本，已确认；账本：冲绳 2027）：冲绳 2027，2027-01-08 至 2027-01-12',
    '- 卡片 K5（记账，待确认）',
  ].join('\n'));
});

test('a conversation without cards has no cards section', async () => {
  const sections = await ledgerMiddleware(reader(), env(tokyo('2027-01-10T09:12:00')), ledgerScope, 'R1').collect(assembly([], true));
  assert.ok(!sections.some(c => c.source === 'ledger-state:cards'));
});

function memoryHost(texts: string[]) {
  const jobs: MemoryJob[] = texts.map((text, i) => ({ runId: `R${i}`, text, ledgerId: null }));
  const done: [string, MemoryCandidate[]][] = [];
  const failed: string[] = [];
  let calls = 0;
  const store = {
    nextMemoryJob: async () => jobs.find(job => !done.some(([id]) => id === job.runId) && !failed.includes(job.runId)) ?? null,
    completeMemoryJob: async (runId: string, candidates: MemoryCandidate[]) => { done.push([runId, candidates]); },
    failMemoryJob: async (runId: string) => { failed.push(runId); },
    memories: async () => [],
  } as unknown as HarnessStore;
  const host: HarnessHost = {
    store, reader: reader(),
    fetch: (async () => { calls++; throw new Error('offline'); }) as typeof fetch,
    emit: () => {},
  };
  return { host, done, failed, calls: () => calls };
}

const credentials = {
  model: { id: 'm', name: 'm', provider: 'test', api: 'anthropic-messages', baseUrl: 'https://example.com', reasoning: false, input: ['text'],
    contextWindow: 1000, maxTokens: 100, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } } as ModelConfig,
  apiKey: 'k', env: env(tokyo('2027-01-10T09:12:00')),
};

test('a message with no sign of a lasting preference skips the memory model call', async () => {
  const { host, done, calls } = memoryHost(['记一笔咖啡 500 日元', '第三天想去美ら海水族馆，附近还有什么值得去的？']);
  await extractMemories(host, credentials);
  assert.deepEqual(done, [['R0', []], ['R1', []]]);
  assert.equal(calls(), 0);
});

test('a message that states a standing rule still goes to the model', async () => {
  const { host, failed, calls } = memoryHost(['以后打车都记到交通，不要记到自驾']);
  await extractMemories(host, credentials);
  assert.ok(calls() > 0);
  assert.deepEqual(failed, ['R0']);
});
