import assert from 'node:assert/strict';
import { withPlaceRef } from '../src/tools/support/turnPlaces.ts';
import { test } from 'node:test';

import { ledgerMiddleware } from '../src/context/middlewares.ts';
import type { Contribution, LedgerReader, ProposalCard, Row } from '../src/ports.ts';
import { chatFunctions, chatSystemPrompt } from '../src/scenes/index.ts';
import { expenseSchema } from '../src/tools/proposeExpense.ts';
import { validateTool } from './support/validateTool.ts';

const ledger: Row = {
  id: 'L1', name: '冲绳 2027', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
  startsOn: '2027-01-08', endsOn: '2027-01-12', timeZone: 'Asia/Tokyo',
};
const plan = (fields: Row): Row => ({
  id: `${fields.title}${fields.startDate ?? ''}`, ledgerId: 'L1', kind: 'sight', placeId: null, endPlaceId: null, startDate: null, startTime: null,
  endDate: null, endTime: null, timeZone: null, endTimeZone: null, confirmation: null, note: null, canceledAt: null, deletedAt: null,
  createdAt: '2026-09-30 00:00:00.000', ...fields,
});
const plans = [
  plan({ title: '美ら海水族館', startDate: '2027-01-10', startTime: '13:00' }),
  plan({ kind: 'meal', title: '午饭', startDate: '2027-01-09', startTime: '12:00' }),
  plan({ kind: 'meal', title: '午饭', startDate: '2027-01-11', startTime: '12:00' }),
  plan({ title: '古宇利岛' }),
  plan({ title: '首里城', startDate: '2027-01-09', canceledAt: '2026-10-01 00:00:00.000' }),
  plan({ title: '万座毛', startDate: '2027-01-10', deletedAt: '2026-10-01 00:00:00.000' }),
];

function reader(dates = true, cards: ProposalCard[] = [], expenses: unknown[] = []): LedgerReader {
  const current = dates ? ledger : { ...ledger, startsOn: null, endsOn: null };
  return {
    ledgerFacts: async () => ({
      ledger: current, exchangeRates: [], participants: [{ id: 'U1', name: '小明', deletedAt: null }], members: [{ participantId: 'U1', actorId: 'A1' }],
      places: [], expenses: expenses as never, transfers: [], plans,
    }),
    activeLedgers: async () => [current], ledger: async () => current, profile: async () => null,
    conversation: async id => ({ id, scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }),
    chatHistory: async () => { throw new Error('History fixture is not configured'); }, referenceMessages: async () => [], proposalCards: async () => cards,
  };
}

const env = { now: Date.parse('2027-01-10T14:00:00+09:00'), locale: 'en-US', timeZone: 'Asia/Tokyo', actorId: 'A1' };
const expense = (extra: Record<string, unknown>) => ({ merchant: '水族馆门票', amount: '2180', currency: 'JPY', payer: '小明', ...extra });
const propose = (extra: Record<string, unknown>, dates = true) =>
  validateTool('propose_expense', expense(extra), { reader: reader(dates), env, conversationId: 'C1' });

test('an expense names its plan by title, ignoring case and spaces', async () => {
  assert.deepEqual(await propose({ plan: ' 美ら海水族館 ' }), { kind: 'proposal', targetLedgerId: null });
  assert.deepEqual(await propose({ plan: '午饭', plan_date: '2027-01-11' }), { kind: 'proposal', targetLedgerId: null });
  assert.deepEqual(await propose({}), { kind: 'proposal', targetLedgerId: null });
});

test('an expense category must be one of the category ids', async () => {
  assert.deepEqual(await propose({ category: 'lodging' }), { kind: 'proposal', targetLedgerId: null });
  assert.deepEqual(await propose({ category: '住宿' }), { error: 'category must be one of: food, drinks, convenience, alcohol, desserts, takeout, groceries, household, transit, flights, taxi, driving, lodging, tickets, visa_insurance, shopping, souvenirs, entertainment, medical, telecom, subscriptions, rent, utilities, other' });
});

test('an expense plan must be one dated, live plan of this trip', async () => {
  assert.deepEqual(await propose({ plan: '午饭' }), { error: '有 2 个「午饭」，请用 plan_date 写明是哪一天的' });
  assert.deepEqual(await propose({ plan: '古宇利岛' }), { error: '「古宇利岛」还没有日期，不能挂' });
  assert.deepEqual(await propose({ plan: '首里城' }), { error: '「首里城」已取消，不能挂' });
  assert.deepEqual(await propose({ plan: '1/10 Sun 13:00 美ら海水族館' }), { error: '找不到行程「1/10 Sun 13:00 美ら海水族館」，plan 只写 <plans> 里日期后面的标题「美ら海水族館」' });
  assert.deepEqual(await propose({ plan: '万座毛' }), { error: '找不到行程「万座毛」，plan 只写 <plans> 里日期后面的标题' });
  assert.deepEqual(await propose({ plan: '午饭', plan_date: '2027-01-10' }), { error: '找不到行程「午饭」，plan 只写 <plans> 里日期后面的标题' });
  assert.deepEqual(await propose({ plan: '美ら海水族館' }, false), { error: '这个账本没有行程' });
  assert.deepEqual(await propose({ plan_date: '2027-01-10' }), { error: '卡片内容无法解析' });
});

test('only trips get the plan fields and the plan instructions', () => {
  const expense = (kind: 'trip' | 'ledger') => chatFunctions(kind).find(tool => tool.definition.name === 'propose_expense')!.definition;
  const schema = (kind: 'trip' | 'ledger') => expense(kind).parameters;
  assert.deepEqual(schema('ledger'), withPlaceRef(expenseSchema));
  assert.deepEqual(schema('trip'), withPlaceRef({
    ...expenseSchema,
    properties: {
      ...expenseSchema.properties,
      plan: { type: 'string', description: 'Title of the plan in <plans> it belongs to; omit when unsure.' },
      plan_date: { type: 'string', description: 'Start date yyyy-MM-dd of that plan; only when two plans share the title.' },
    },
  }));
  const tripInstructions = expense('trip').instructions!;
  assert.ok(chatSystemPrompt('trip', false, true, false, false, 'classic').includes(tripInstructions));
  assert.ok(!chatSystemPrompt('ledger').includes(tripInstructions));
});

test('recorded expenses say which plan they are for, and pending expense cards where they will go', async () => {
  const spend = {
    expense: { id: 'E1', merchant: '水族馆门票', currency: 'JPY', occurredAt: '2027-01-10 04:10:00.000', timeZone: 'Asia/Tokyo', placeId: null,
      planId: '美ら海水族館2027-01-10', deletedAt: null },
    lines: [{ id: 'E1L', kind: 'item', splitRule: 'weighted', amountMinor: '2180', sortOrder: '0' }],
    consumers: [{ lineId: 'E1L', participantId: 'U1', weight: '1', exactMinor: null }],
    payments: [{ participantId: 'U1', amountMinor: '2180' }],
  };
  const cards: ProposalCard[] = [{ id: 'K1', kind: 'proposal', targetLedgerName: null, state: null,
    payload: JSON.stringify(expense({ plan: '美ら海水族館' })) }];
  const scope = { kind: 'ledger' as const, ledgerId: 'L1', defaultTargetId: null };
  const sections = await ledgerMiddleware(reader(true, cards, [spend]), env, scope, 'R1').collect({
    sessionId: 'S1', isNewSession: true, isAfterTools: false, conversationId: 'C1', userMessageId: 'M1', previousContributions: [], history: [],
  });
  const text = (source: string) => (sections.find((c: Contribution) => c.source === source)!.content[0] as { text: string }).text;
  assert.equal(text('ledger-state:expenses'),
    '<expenses note="Newest first, at most 20.">\n- expense E1: 1/10 13:10 水族馆门票 2180 JPY, paid by 小明, split by 1, for 美ら海水族館\n</expenses>');
  assert.equal(text('ledger-state:cards'), '<cards>\n- card K1 (expense, pending): 水族馆门票 2180 JPY → 美ら海水族館\n</cards>');
});

test('an expense in a conversation with an unknown scope is malformed', async () => {
  const odd = { ...reader(), conversation: async (id: string) => ({ id, scope: 'group', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null }) } as unknown as LedgerReader;
  const result = await validateTool('propose_expense', expense({}), { reader: odd, env, conversationId: 'C1' });
  assert.ok('error' in (result as object));
});
