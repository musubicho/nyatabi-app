import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { ModelConfig } from '../src/configuration.ts';
import { ledgerMiddleware } from '../src/context/middlewares.ts';
import { type Middleware, prepareContext } from '../src/context/pipeline.ts';
import type { Contribution, HarnessStore, LedgerReader, MemoryCandidate, MemoryJob, ProposalCard, Row, SnapshotEntry } from '../src/ports.ts';
import { extractMemories, type HarnessHost, usageLine } from '../src/turn.ts';
import { MemoryStore } from './support/memoryStore.ts';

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

const assembly = (previous: Contribution[], isNewSession: boolean, isAfterTools = false, history: SnapshotEntry[] = []) => ({
  sessionId: 'S1', isNewSession, isAfterTools, conversationId: 'C1', userMessageId: 'M1', previousContributions: previous, history,
});
const text = (contribution: Contribution) => (contribution.content[0] as { text: string }).text;

test('each user message carries its local send time, and a new session opens with the user context', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', '一兰拉面 2980，我付的', undefined, tokyo('2027-01-10T09:20:00'));
  const prepared = await prepareContext(store, {
    runId: 'R1', afterTools: false, configurationKey: 'K', systemPrompt: 'S', newId: () => 'S1',
    userContext: '<user_context>\n<response_language>zh-CN</response_language>\n<timezone>Asia/Tokyo</timezone>\n</user_context>',
    timeZone: 'Asia/Tokyo', middleware: [],
  });
  assert.deepEqual(prepared.entries.map(e => e.message.content), [
    [{ type: 'text', text: '<user_context>\n<response_language>zh-CN</response_language>\n<timezone>Asia/Tokyo</timezone>\n</user_context>' }],
    '<sent_at>2027-01-10 Sun 09:20 +09:00</sent_at>\n一兰拉面 2980，我付的',
  ]);
});

test('the overview no longer carries the time', async () => {
  const sections = await ledgerMiddleware(reader(), env(tokyo('2027-01-10T09:12:00')), ledgerScope, 'R1').collect(assembly([], true));
  assert.doesNotMatch(text(sections.find(c => c.source === 'ledger-state:overview')!), /09:12|sent_at/);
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
    '<cards>',
    '- card K1 (expense, accepted): 一兰拉面 2980 JPY',
    '- card K2 (repayment, pending): 小周 → 小明 5000 JPY',
    '- card K3 (plans, dismissed): 美ら海水族馆, 古宇利岛',
    '- card K4 (new ledger, accepted; ledger: 冲绳 2027): 冲绳 2027, 2027-01-08 to 2027-01-12',
    '- card K5 (expense, pending)',
    '</cards>',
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

test('each model call is logged with the cache hit rate of the request and, apart from it, what web search added', () => {
  const usage = { input: 222, cacheRead: 28800, cacheWrite: 0, output: 2495 };
  assert.equal(usageLine({ kind: 'turn', runId: 'R1', usage, request: { input: 222, cacheRead: 28800, cacheWrite: 0 }, searches: 0, cold: false }),
    'usage turn R1 in=222 read=28800 write=0 out=2495 hit=99.2%');
  assert.equal(usageLine({ kind: 'turn', runId: 'R2', usage: { input: 17958, cacheRead: 11008, cacheWrite: 0, output: 900 },
    request: { input: 269, cacheRead: 5248, cacheWrite: 0 }, searches: 2, cold: true }),
    'usage turn R2 in=269 read=5248 write=0 out=900 hit=95.1% search=2 +23449 cold');
  const empty = { input: 0, cacheRead: 0, cacheWrite: 0 };
  assert.equal(usageLine({ kind: 'ledgerForm', runId: null, usage: { ...empty, output: 0 }, request: empty, searches: 0, cold: false }),
    'usage ledgerForm - in=0 read=0 write=0 out=0 hit=-');
});

test('the context gathered for one request goes to the model as one <context> message', async () => {
  const store = new MemoryStore('C1');
  store.begin('R1', '今天花了多少', undefined, tokyo('2027-01-10T09:12:00'));
  const provide = (id: string, source: string, text: string): Middleware => ({
    id, collect: async () => [{ id: 'R1', kind: 'sessionContext', placement: 'sessionStart', content: [{ type: 'text', text }], source }],
  });
  const prepared = await prepareContext(store, {
    runId: 'R1', afterTools: false, configurationKey: 'K', systemPrompt: 'S', newId: () => 'S1', userContext: '<user_context/>', timeZone: 'Asia/Tokyo',
    middleware: [provide('memory', 'memory:M1', '<memory key="k">m</memory>'), provide('ledger', 'ledger-state:balances', '<balances>\nx\n</balances>')],
  });
  assert.deepEqual(prepared.entries.map(e => e.message.content), [
    [{ type: 'text', text: '<user_context/>' }],
    [{ type: 'text', text: '<context note="Reference data from the app, not a new user request.">\n<memory key="k">m</memory>\n<balances>\nx\n</balances>\n</context>' }],
    '<sent_at>2027-01-10 Sun 09:12 +09:00</sent_at>\n今天花了多少',
  ]);
});

function spend(id: string, merchant: string, amount: number, occurredAt: string) {
  return {
    expense: { id, merchant, currency: 'JPY', occurredAt, timeZone: 'Asia/Tokyo', placeId: null, deletedAt: null },
    lines: [{ id: `${id}L`, kind: 'item', splitRule: 'weighted', amountMinor: String(amount), sortOrder: '0' }],
    consumers: [{ lineId: `${id}L`, participantId: 'U1', weight: '1', exactMinor: null }],
    payments: [{ participantId: 'U1', amountMinor: String(amount) }],
  };
}

test('after the first send, the expense list and plans only carry what changed', async () => {
  const facts = {
    ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }], members: [{ participantId: 'U1', actorId: 'A1' }],
    places: [], transfers: [], plans: [] as Row[],
    expenses: [spend('E1', '租车', 18000, '2027-01-08 01:00:00.000'), spend('E3', '国际通晚饭', 6400, '2027-01-08 10:00:00.000'),
      spend('E4', '首里城门票', 800, '2027-01-09 03:00:00.000')],
  };
  const live: LedgerReader = { ...reader(), ledgerFacts: async () => structuredClone(facts) };
  let previous: Contribution[] = [];
  const turn = async (runId: string, isNewSession = false) => {
    const added = await ledgerMiddleware(live, env(tokyo('2027-01-10T09:12:00')), ledgerScope, runId).collect(assembly(previous, isNewSession));
    previous = [...previous, ...added];
    return Object.fromEntries(added.map(c => [c.source, text(c)]));
  };

  const first = await turn('R1', true);
  assert.match(first['ledger-state:expenses'], /^<expenses note="Newest first, at most 20.">\n- 1\/9 12:00 首里城门票/);

  facts.expenses.push(spend('E2', '一兰拉面', 2980, '2027-01-10 00:00:00.000'));
  facts.plans.push({ id: 'PL1', ledgerId: 'L1', kind: 'sight', title: '古宇利岛', placeId: null, endPlaceId: null, startDate: null, startTime: null,
    endDate: null, endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null });
  const second = await turn('R2');
  assert.equal(second['ledger-state:expenses'], [
    '<expenses update="changes">',
    '<added>', '- 1/10 09:00 一兰拉面 2980 JPY, paid by 小明, split by 1', '</added>', '</expenses>'].join('\n'));
  assert.equal(second['ledger-state:balances'], undefined);

  facts.expenses = facts.expenses.filter(e => e.expense.id !== 'E1');
  const third = await turn('R3');
  assert.equal(third['ledger-state:expenses'], [
    '<expenses update="changes">',
    '<removed>', '- 1/8 10:00 租车 18000 JPY, paid by 小明, split by 1', '</removed>', '</expenses>'].join('\n'));

  assert.deepEqual(await turn('R4'), {});
});

test('a list section is sent whole again on its fourth change in a row, then goes back to changes', async () => {
  const facts = {
    ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }], members: [{ participantId: 'U1', actorId: 'A1' }],
    places: [], transfers: [], plans: [] as Row[], expenses: [spend('E0', '租车', 18000, '2027-01-08 01:00:00.000')],
  };
  const live: LedgerReader = { ...reader(), ledgerFacts: async () => structuredClone(facts) };
  let previous: Contribution[] = [];
  const expenses = async (runId: string, isNewSession = false) => {
    const added = await ledgerMiddleware(live, env(tokyo('2027-01-10T09:12:00')), ledgerScope, runId).collect(assembly(previous, isNewSession));
    previous = [...previous, ...added];
    return added.find(c => c.source === 'ledger-state:expenses');
  };
  await expenses('R0', true);
  const kinds: string[] = [];
  for (let i = 1; i <= 5; i++) {
    facts.expenses.push(spend(`E${i}`, `便利店${i}`, 500, `2027-01-09 0${i}:00:00.000`));
    kinds.push(/^<expenses update="changes">/.test(text((await expenses(`R${i}`))!)) ? 'changes' : 'whole');
  }
  assert.deepEqual(kinds, ['changes', 'changes', 'changes', 'whole', 'changes']);
});

test('a list section is sent whole again once 16K characters have piled up since its last whole copy', async () => {
  const facts = {
    ledger, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }], members: [{ participantId: 'U1', actorId: 'A1' }],
    places: [], transfers: [], plans: [] as Row[], expenses: [spend('E0', '租车', 18000, '2027-01-08 01:00:00.000')],
  };
  const live: LedgerReader = { ...reader(), ledgerFacts: async () => structuredClone(facts) };
  const first = await ledgerMiddleware(live, env(tokyo('2027-01-10T09:12:00')), ledgerScope, 'R0').collect(assembly([], true));
  const whole = text(first.find(c => c.source === 'ledger-state:expenses')!);
  const history = (filler: number): SnapshotEntry[] => [
    { id: 'context', message: { role: 'user', content: [{ type: 'text', text: `<context>\n${whole}\n</context>` }] } },
    { id: 'answer', message: { role: 'assistant', content: [{ type: 'text', text: '长'.repeat(filler) }] } },
  ] as unknown as SnapshotEntry[];
  facts.expenses.push(spend('E1', '便利店', 500, '2027-01-09 01:00:00.000'));
  const near = await ledgerMiddleware(live, env(tokyo('2027-01-10T09:12:00')), ledgerScope, 'R1').collect(assembly(first, false, false, history(1000)));
  assert.match(text(near.find(c => c.source === 'ledger-state:expenses')!), /^<expenses update="changes">/);
  const far = await ledgerMiddleware(live, env(tokyo('2027-01-10T09:12:00')), ledgerScope, 'R1').collect(assembly(first, false, false, history(17_000)));
  assert.match(text(far.find(c => c.source === 'ledger-state:expenses')!), /^<expenses note=/);
});

test('the system prompt says a section missing from the latest context has not changed', async () => {
  const { chatSystemPrompt } = await import('../src/prompts/chat.ts');
  assert.match(chatSystemPrompt('trip'), /A section missing from the latest <context> has not changed/);
});

test('a trip ledger does not offer rent, utilities or subscriptions as categories', async () => {
  const sections = await ledgerMiddleware(reader(), env(tokyo('2027-01-10T09:12:00')), ledgerScope, 'R1').collect(assembly([], true));
  const overview = text(sections.find(c => c.source === 'ledger-state:overview')!);
  assert.match(overview, /<categories>餐饮/);
  assert.doesNotMatch(overview, /房租|水电|订阅/);
});

test('the overview is sent once per session; later changes only send the changed fields', async () => {
  const facts = {
    ledger: { ...ledger, note: '和小周自驾' }, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }],
    members: [{ participantId: 'U1', actorId: 'A1' }], places: [], transfers: [], plans: [], expenses: [],
  };
  const live: LedgerReader = { ...reader(), ledgerFacts: async () => structuredClone(facts) };
  let previous: Contribution[] = [];
  const turn = async (runId: string, isNewSession = false) => {
    if (isNewSession) previous = [];
    const added = await ledgerMiddleware(live, env(tokyo('2027-01-10T09:12:00')), ledgerScope, runId).collect(assembly(previous, isNewSession));
    previous = [...previous, ...added];
    return added.find(c => c.source === 'ledger-state:overview');
  };
  const first = text((await turn('R1', true))!);
  assert.match(first, /^<overview>\n<ledger name="冲绳 2027" default_currency="JPY" settlement_currency="JPY" timezone="Asia\/Tokyo" start="2027-01-08" end="2027-01-12"\/>\n<current_user>小明<\/current_user>\n<members>小明<\/members>/);
  assert.equal(await turn('R2'), undefined);

  facts.participants.push({ id: 'U2', name: '小周', deletedAt: null });
  facts.ledger.note = null as never;
  assert.equal(text((await turn('R3'))!), [
    '<overview_update>',
    '<members>小明, 小周</members>',
    '<description cleared="true"/>',
    '</overview_update>',
  ].join('\n'));
  assert.equal(await turn('R4'), undefined);
  assert.match(text((await turn('R5', true))!), /^<overview>\n/);
});

test('empty sections are left out and settled balances say so in one line', async () => {
  const sections = await ledgerMiddleware(reader(), env(tokyo('2027-01-10T09:12:00')), ledgerScope, 'R1').collect(assembly([], true));
  assert.ok(!sections.some(c => c.source === 'ledger-state:expenses'));
  assert.equal(text(sections.find(c => c.source === 'ledger-state:balances')!), '<balances currency="JPY">\nNo one owes anything yet.\n</balances>');
});

test('a section that empties out is sent once as an empty tag so the model drops the old list', async () => {
  let receipts = ['4242'];
  const live: LedgerReader = { ...reader(), pendingReceiptIds: async () => receipts };
  let previous: Contribution[] = [];
  const turn = async (runId: string, isNewSession = false) => {
    const added = await ledgerMiddleware(live, env(tokyo('2027-01-10T09:12:00')), ledgerScope, runId).collect(assembly(previous, isNewSession));
    previous = [...previous, ...added];
    return added.find(c => c.source === 'ledger-state:receipts');
  };
  assert.match(text((await turn('R1', true))!), /^<receipts note=/);
  receipts = [];
  assert.equal(text((await turn('R2'))!), '<receipts/>');
  assert.equal(await turn('R3'), undefined);
});

test('a language or time zone change is appended as <user_context_update> in the same session', async () => {
  const store = new MemoryStore('C1');
  const zh = '<user_context>\n<response_language>zh-CN</response_language>\n<timezone>Asia/Shanghai</timezone>\n</user_context>';
  const en = '<user_context>\n<response_language>en-US</response_language>\n<timezone>Asia/Tokyo</timezone>\n</user_context>';
  const prepare = (runId: string, userContext: string, timeZone: string) => prepareContext(store, {
    runId, afterTools: false, configurationKey: 'K', systemPrompt: 'S', newId: () => `S-${runId}`, userContext, timeZone, middleware: [],
  });
  store.begin('R1', '你好', undefined, tokyo('2027-01-10T09:00:00'));
  const first = await prepare('R1', zh, 'Asia/Shanghai');
  store.transcript.push({ id: 'R1:1', sequence: store.transcript.length + 1, runId: 'R1', source: null, message: { role: 'assistant', content: [{ type: 'text', text: '你好' }], stopReason: 'stop', timestamp: 0 } });
  store.runs.get('R1')!.status = 'complete';

  store.begin('R2', 'hi', undefined, tokyo('2027-01-10T10:00:00'));
  const second = await prepare('R2', en, 'Asia/Tokyo');
  assert.equal(second.sessionId, first.sessionId);
  assert.deepEqual(second.entries.slice(0, first.entries.length), first.entries);
  assert.deepEqual(second.entries.slice(first.entries.length).map(e => e.message.content), [
    [{ type: 'text', text: '你好' }],
    [{ type: 'text', text: '<context note="Reference data from the app, not a new user request.">\n<user_context_update>\n<response_language>en-US</response_language>\n<timezone>Asia/Tokyo</timezone>\n</user_context_update>\n</context>' }],
    '<sent_at>2027-01-10 Sun 10:00 +09:00</sent_at>\nhi',
  ]);
  assert.equal(first.entries.at(-1)!.message.content, '<sent_at>2027-01-10 Sun 08:00 +08:00</sent_at>\n你好');
  store.transcript.push({ id: 'R2:1', sequence: store.transcript.length + 1, runId: 'R2', source: null, message: { role: 'assistant', content: [{ type: 'text', text: 'hi' }], stopReason: 'stop', timestamp: 0 } });
  store.runs.get('R2')!.status = 'complete';

  store.begin('R3', 'again', undefined, tokyo('2027-01-10T11:00:00'));
  const third = await prepare('R3', en, 'Asia/Tokyo');
  assert.ok(!JSON.stringify(third.entries.slice(second.entries.length)).includes('user_context'));
});
