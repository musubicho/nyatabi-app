import assert from 'node:assert/strict';
import { test } from 'node:test';

import { openCapsule } from '../src/capsule.ts';
import type { ModelConfig } from '../src/configuration.ts';
import { chatToolDefinitions, groupCapsule, groupCards, type GroupMessage, groupMessageText, groupTranscript, type InterveneContext, interventionQuestions, isAcknowledgement, isMessageLabel, pickIntent,
  shouldConsider } from '../src/index.ts';
import type { LedgerFacts, Memory } from '../src/ports.ts';
import { chatSystemPrompt } from '../src/scenes/index.ts';
import { runTurn } from '../src/turn.ts';

const model: ModelConfig = {
  id: 'fixture', name: 'fixture', provider: 'openai', api: 'openai-completions', baseUrl: 'https://fixture.invalid/v1',
  reasoning: false, input: ['text'], contextWindow: 4096, maxTokens: 256, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
};
const now = Date.UTC(2026, 9, 15, 3, 0);
const env = { now, locale: 'en-US', timeZone: 'Asia/Tokyo', actorId: 'A1' };

function sse(deltas: unknown[], finish = 'stop') {
  const chunks = [...deltas.map(delta => ({ delta, finish_reason: null })), { delta: {}, finish_reason: finish }];
  return new Response(chunks.map(choice => `data: ${JSON.stringify({ id: 'r', choices: [{ index: 0, ...choice }] })}\n\n`).join('') + 'data: [DONE]\n\n',
    { headers: { 'content-type': 'text/event-stream' } });
}
const toolCall = (name: string, args: unknown) =>
  sse([{ tool_calls: [{ index: 0, id: 'call-1', type: 'function', function: { name, arguments: JSON.stringify(args) } }] }], 'tool_calls');
const say = (text: string) => sse([{ content: text }]);

const facts: LedgerFacts = {
  ledger: { id: 'L1', name: 'Kyoto', defaultCurrency: 'JPY', settlementCurrency: 'JPY', deletedAt: null, archivedAt: null, note: null,
    startsOn: '2026-10-14', endsOn: '2026-10-18', timeZone: 'Asia/Tokyo' },
  exchangeRates: [],
  participants: [{ id: 'P1', name: 'Aki', deletedAt: null }, { id: 'P2', name: 'Ben', deletedAt: null }, { id: 'P3', name: 'Chie', deletedAt: null }],
  members: [{ participantId: 'P1', actorId: 'A1' }, { participantId: 'P2', actorId: 'A2' }, { participantId: 'P3', actorId: 'A3' }],
  places: [], expenses: [], transfers: [], plans: [],
};

let next = 0;
function message(fields: Partial<GroupMessage>): GroupMessage {
  next += 1;
  return { id: String(1000 + next), senderParticipantId: 'P2', senderName: 'Ben', kind: 'text', body: 'hello there', createdAt: now - 60_000 + next, isAgent: false, ...fields };
}
const agent = (fields: Partial<GroupMessage>) => message({ senderParticipantId: 'agent', senderName: 'Musubi', isAgent: true, ...fields });
const textOf = (entry: { message: Record<string, any> }) => entry.message.content[0].text as string;

function memory(fields: Partial<Memory>): Memory {
  return { id: `m${++next}`, version: 1, subjectParticipantId: null, ledgerId: 'L1', feature: 'diet.allergy', lifetime: 'long', source: 'stated',
    observations: 1, expiresAt: null, text: 'allergic to shrimp', deleted: false, sourceSessionId: null, ...fields };
}

test('a group transcript renders member lines, merges assistant replies, leaves cards out and ends with the trigger', () => {
  const messages = [
    message({ body: 'Dinner at Ichiran?', createdAt: Date.UTC(2026, 9, 15, 2, 5) }),
    message({ kind: 'image', body: '' }),
    message({ kind: 'image', body: 'the menu' }),
    message({ kind: 'location', body: '', location: { name: 'Kyoto Station' } }),
    message({ kind: 'location', body: '', location: {} }),
    message({ kind: 'liveLocation', body: '' }),
    agent({ body: 'Ichiran is 5 minutes away.' }),
    agent({ kind: 'agentCard', body: '', card: { kind: 'proposal', state: 'accepted', payload: { merchant: 'Ichiran', amount: '4800', currency: 'JPY' } } }),
    agent({ body: 'Logged it.' }),
    message({ senderParticipantId: 'P1', senderName: 'Aki', body: '@Musubi split it with Chie', mentions: ['agent'], createdAt: now }),
    message({ body: 'after the trigger' }),
  ];
  const trigger = messages[9];
  const { transcript, run } = groupTranscript(messages, { runId: 'R1', triggerId: trigger.id, timeZone: 'Asia/Tokyo' });
  assert.deepEqual(transcript.map(textOf), [
    'Ben (2026-10-15 Thu 11:05): Dinner at Ichiran?',
    'Ben (2026-10-15 Thu 11:59): [Image]',
    'Ben (2026-10-15 Thu 11:59): [Image] the menu',
    'Ben (2026-10-15 Thu 11:59): [Location: Kyoto Station]',
    'Ben (2026-10-15 Thu 11:59): [Location]',
    'Ben (2026-10-15 Thu 11:59): [Live location]',
    'Ichiran is 5 minutes away.\n<next/>\nLogged it.',
    'Aki (2026-10-15 Thu 12:00): @Musubi split it with Chie',
  ]);
  assert.deepEqual(transcript.map(entry => entry.message.role), ['user', 'user', 'user', 'user', 'user', 'user', 'assistant', 'user']);
  assert.deepEqual(transcript.map(entry => entry.sequence), [1, 2, 3, 4, 5, 6, 7, 8]);
  assert.deepEqual(transcript.filter(entry => entry.runId).map(entry => entry.id), [trigger.id]);
  assert.deepEqual(transcript.filter(entry => 'timestamp' in entry.message).map(entry => entry.id), [trigger.id]);
  assert.deepEqual(run, { id: 'R1', userMessageId: trigger.id, status: 'running', createdAt: now });
});

test('earlier cards become context lines with their state and asker, never assistant text', async () => {
  const card = (state: string | null, invokedBy: string | null, payload: unknown) =>
    agent({ kind: 'agentCard', body: '', invokedBy, card: { kind: 'proposal', state, payload } });
  const outside = card('pending', 'P1', { merchant: 'Old', amount: '1', currency: 'JPY' });
  const taxi = card('pending', 'P2', { merchant: 'Taxi', amount: '2400', currency: 'JPY' });
  const lunch = card('accepted', 'P1', JSON.stringify({ merchant: 'Lunch', amount: '6000', currency: 'JPY' }));
  const legacy = card(null, null, { merchant: 'Soba', amount: '900', currency: 'JPY' });
  const trigger = message({ senderParticipantId: 'P1', senderName: 'Aki', body: '@Musubi who still has to confirm?', mentions: ['agent'], createdAt: now });
  const messages = [outside, message({ body: 'taxi was 2400' }), taxi, lunch, legacy, trigger, card('pending', 'P1', { merchant: 'Later', amount: '1', currency: 'JPY' })];
  const options = { runId: 'R1', triggerId: trigger.id, timeZone: 'Asia/Tokyo', limit: 4 };
  assert.deepEqual(groupCards(messages, options, facts), [
    { id: taxi.id, kind: 'proposal', targetLedgerName: null, state: 'pending', payload: '{"merchant":"Taxi","amount":"2400","currency":"JPY"}', requestedBy: 'Ben' },
    { id: lunch.id, kind: 'proposal', targetLedgerName: null, state: 'accepted', payload: '{"merchant":"Lunch","amount":"6000","currency":"JPY"}', requestedBy: 'Aki' },
    { id: legacy.id, kind: 'proposal', targetLedgerName: null, state: null, payload: '{"merchant":"Soba","amount":"900","currency":"JPY"}', requestedBy: null },
  ]);
  const snapshot = groupCapsule({ conversationId: 'G1', facts, messages, memories: [], ...options });
  assert.ok(snapshot.transcript.every(entry => entry.message.role === 'user'));
  assert.ok(!JSON.stringify(snapshot.transcript).includes('[Card'));
  const capsule = openCapsule(snapshot);
  const bodies: any[] = [];
  const turn = runTurn({
    store: capsule.store, reader: capsule.reader, emit: () => {}, executionLocation: 'server', cloudEnabled: true,
    fetch: async (_url, init) => { bodies.push(JSON.parse(String(init?.body))); return say('Ben still has to confirm the taxi.'); },
  }, { runId: 'R1', conversationId: 'G1', scope: { kind: 'group', ledgerId: 'L1', defaultTargetId: null }, recover: true, model, apiKey: 'k', env });
  assert.deepEqual(await turn.result, { status: 'complete' });
  const request = JSON.stringify(bodies[0]);
  assert.ok(request.includes(`- card ${taxi.id} (expense, pending; asked by Ben): Taxi 2400 JPY`));
  assert.ok(request.includes(`- card ${lunch.id} (expense, accepted; asked by Aki): Lunch 6000 JPY`));
  assert.ok(request.includes(`- card ${legacy.id} (expense, pending): Soba 900 JPY`));
  assert.ok(!request.includes('[Card') && !request.includes('Old 1 JPY') && !request.includes('Later 1 JPY'));
  assert.ok(bodies[0].messages.every((m: { role: string }) => m.role !== 'assistant'));
});

test('a message label is a whole bubble shaped like a card or media placeholder', () => {
  for (const text of ['[Card: expense, pending] Taxi 2400 JPY', '  [Card: expense, accepted]  ', '[Card: plan changes, dismissed] Dinner moved', '[Card]', '[Image]',
    ' [Location: Kyoto Station] ', '[Location]', '[Live location]']) assert.equal(isMessageLabel(text), true, text);
  for (const text of ['Card is ready: [Card: expense, pending]', 'Taxi 2400 JPY', '[Card: expense, pending] Taxi\nShall I log it?', '[Note] hi', '',
    '[Image] nice photo!', '[Location: Tokyo Tower] is close by', '[Live location] still on?', '[Location] works', '[Card] here it is',
    '[Card: receipt, pending] Taxi', '[Card: expense, waiting] Taxi', '[Card: expense, pending]Taxi']) {
    assert.equal(isMessageLabel(text), false, text);
  }
});

test('a group transcript keeps at most the limit before the trigger and refuses an agent trigger', () => {
  const messages = Array.from({ length: 60 }, (_, i) => message({ body: `message ${i}` }));
  const { transcript } = groupTranscript(messages, { runId: 'R1', triggerId: messages[55].id, timeZone: 'UTC' });
  assert.equal(transcript.length, 51);
  assert.match(textOf(transcript[0]), /message 5$/);
  assert.match(textOf(transcript.at(-1)!), /message 55$/);
  assert.equal(groupTranscript(messages, { runId: 'R1', triggerId: messages[2].id, timeZone: 'UTC', limit: 1 }).transcript.length, 2);
  const reply = agent({ body: 'hi' });
  assert.throws(() => groupTranscript([...messages, reply], { runId: 'R1', triggerId: reply.id, timeZone: 'UTC' }));
  assert.throws(() => groupTranscript(messages, { runId: 'R1', triggerId: 'missing', timeZone: 'UTC' }));
});

test('a group capsule carries only participant memories of its ledger and a reference-free conversation', () => {
  const trigger = message({ mentions: ['agent'] });
  const kept = memory({ subjectParticipantId: 'P2' });
  const snapshot = groupCapsule({ conversationId: 'G1', runId: 'R1', triggerId: trigger.id, timeZone: 'Asia/Tokyo', facts, messages: [trigger],
    memories: [kept, memory({}), memory({ ledgerId: null }), memory({ subjectParticipantId: 'P2', ledgerId: 'L9' })] });
  assert.deepEqual(snapshot.memories, [kept]);
  assert.deepEqual(snapshot.reader.conversations.G1, { id: 'G1', scope: 'ledger', ledgerId: 'L1', referenceConversationId: null, referenceUntil: null });
  assert.equal(snapshot.reader.ledgers.L1, facts.ledger);
  assert.deepEqual(snapshot.runs, [{ id: 'R1', userMessageId: trigger.id, status: 'running', createdAt: trigger.createdAt }]);
});

test('the group scene offers trip and poll tools without location, nearby search, chat history or new ledgers', () => {
  const names = (readOnly: boolean, cloud: boolean) => chatToolDefinitions('group', false, readOnly, cloud).map(tool => tool.name);
  assert.deepEqual(names(false, true), ['propose_expense', 'propose_repayment', 'propose_plans', 'propose_plan_changes',
    'propose_booking', 'query_expenses', 'get_expense', 'calculate', 'find_poll_places', 'propose_poll', 'add_poll_places', 'find_backup_places']);
  assert.deepEqual(names(true, true), ['query_expenses', 'get_expense', 'calculate', 'find_poll_places', 'find_backup_places']);
  assert.ok(!names(false, true).some(name => ['get_current_location', 'search_nearby_places', 'search_chat_history', 'read_chat_history', 'propose_ledger']
    .includes(name)));
  assert.ok(chatToolDefinitions('group', false, false, true).every(tool => tool.execution !== 'client'));
  assert.match(chatSystemPrompt('group', true, false, false, true), /For other nearby requests, use web search when you have it, or ask which area/);
});

function groupTurn(memories: Memory[], replies: Response[]) {
  const trigger = message({ senderParticipantId: 'P1', senderName: 'Aki', body: '@Musubi what should we eat?', mentions: ['agent'], createdAt: now });
  const snapshot = groupCapsule({ conversationId: 'G1', runId: 'R1', triggerId: trigger.id, timeZone: 'Asia/Tokyo', facts, memories,
    messages: [message({ body: 'I am starving' }), agent({ body: 'Want ramen?' }), trigger] });
  const capsule = openCapsule(snapshot);
  const bodies: any[] = [];
  const turn = runTurn({
    store: capsule.store, reader: capsule.reader, emit: () => {}, executionLocation: 'server', cloudEnabled: true,
    fetch: async (_url, init) => { bodies.push(JSON.parse(String(init?.body))); return replies.shift()!; },
  }, { runId: 'R1', conversationId: 'G1', scope: { kind: 'group', ledgerId: 'L1', defaultTargetId: null }, recover: true, model, apiKey: 'k', env });
  return { capsule, bodies, result: turn.result };
}

test('a group turn injects only participant memories, including the asker, and never personal ones', async () => {
  const memories = [
    memory({ subjectParticipantId: 'P2', text: 'allergic to shrimp' }),
    memory({ subjectParticipantId: 'P1', feature: 'diet.restriction', text: 'vegetarian' }),
    memory({ subjectParticipantId: null, text: 'hates natto' }),
    memory({ subjectParticipantId: null, ledgerId: null, feature: 'style.reply', text: 'likes long answers' }),
    memory({ subjectParticipantId: null, ledgerId: null, feature: 'diet.taste', text: 'loves spicy food' }),
  ];
  const { bodies, result } = groupTurn(memories, [say('Try the vegetarian ramen at Ichiran.')]);
  assert.deepEqual(await result, { status: 'complete' });
  const request = JSON.stringify(bodies[0]);
  assert.match(request, /Ben: allergic to shrimp/);
  assert.match(request, /Aki: vegetarian/);
  for (const text of ['hates natto', 'likes long answers', 'loves spicy food', 'about_user', 'memory_recall', 'me, this trip']) assert.ok(!request.includes(text), text);
  assert.match(request, /This is the trip's group chat/);
  assert.match(request, /Ben \(2026-10-15 Thu 11:59\): I am starving/);
  assert.match(request, /<current_user>Aki<\/current_user>/);
  assert.ok(!request.includes('<reference_conversation'));
  const roles = bodies[0].messages.map((m: { role: string }) => m.role);
  assert.equal(roles.at(-1), 'user');
  assert.ok(roles.includes('assistant'));
});

test('a group turn proposes cards on the server and refuses a nearby search', async () => {
  const { capsule, bodies, result } = groupTurn([], [
    toolCall('search_nearby_places', { query: 'ramen', need: 'lookup' }),
    toolCall('propose_expense', { merchant: 'Ichiran', amount: '4800', currency: 'JPY', payer: 'Aki' }),
    say('Card is ready, Aki.'),
  ]);
  assert.deepEqual(await result, { status: 'complete' });
  const results = capsule.store.transcript.filter(entry => entry.message.role === 'toolResult').map(entry => entry.message);
  assert.deepEqual(results.map(r => [r.toolName, r.isError]), [['search_nearby_places', true], ['propose_expense', false]]);
  assert.match(results[0].content[0].text, /Tool search_nearby_places not found/);
  assert.deepEqual(capsule.store.cards.map(card => card.kind), ['proposal']);
  assert.equal(bodies.length, 3);
});

test('the rule gate skips agent, mention, media-only, short and acknowledgement messages', () => {
  const context: InterveneContext = { agentParticipantId: 'agent', now, lastAgentReplyAt: null, senderEnabled: true, senderCoolingDown: false, hourlyCapReached: false,
    jevBudgetExhausted: false };
  const consider = (fields: Partial<GroupMessage>, overrides: Partial<InterveneContext> = {}) => shouldConsider(message(fields), { ...context, ...overrides });
  assert.equal(consider({ body: 'I paid 3000 yen for the taxi' }), true);
  assert.equal(consider({ body: '我刚付了打车钱' }), true);
  assert.equal(consider(agent({ body: 'I paid 3000 yen for the taxi' })), false);
  assert.equal(consider({ body: '@Musubi I paid 3000 yen', mentions: ['agent'] }), false);
  assert.equal(consider({ kind: 'image', body: '' }), false);
  assert.equal(consider({ kind: 'image', body: 'receipt from the taxi' }), true);
  assert.equal(consider({ kind: 'location', body: '', location: { name: 'Kyoto Station' } }), false);
  assert.equal(consider({ kind: 'liveLocation', body: '' }), false);
  assert.equal(consider({ kind: 'poll', body: 'Where should we eat tonight?' }), false);
  for (const body of ['ok', '好的', '👍👍👍👍', 'abc 😂😂', '好吧!!']) assert.equal(consider({ body }), false, body);
  for (const body of ['okay', 'Thank you!', 'hahaha', 'Sounds good 👍', '好的好的', '收到收到', '哈哈哈哈', 'ありがとう', 'wwww', '了解です']) {
    assert.equal(consider({ body }), false, body);
  }
  assert.equal(consider({ body: 'ok see you at the station' }), true);
  const body = 'Who paid for lunch?';
  assert.equal(consider({ body }, { lastAgentReplyAt: now - 60_000 }), false);
  assert.equal(consider({ body }, { lastAgentReplyAt: now - 121_000 }), true);
  assert.equal(consider({ body }, { senderEnabled: false }), false);
  assert.equal(consider({ body }, { senderCoolingDown: true }), false);
  assert.equal(consider({ body }, { hourlyCapReached: true }), false);
  assert.equal(consider({ body }, { jevBudgetExhausted: true }), false);
});

test('acknowledgement lists cover English, Chinese and Japanese', () => {
  for (const text of ['OK!', 'got it', '收到', '没问题', 'りょうかい', 'なるほど', '草草']) assert.equal(isAcknowledgement(text), true, text);
  for (const text of ['ok lets book it', '明天去哪', '', '😂']) assert.equal(isAcknowledgement(text), false, text);
});

test('the intervention question is one choice over the six intents with earlier messages as context', () => {
  const earlier = Array.from({ length: 12 }, (_, i) => message({ body: `earlier ${i}` }));
  const batch = [message({ body: 'I paid 3000 for the taxi' }), message({ senderName: 'Chie', kind: 'image', body: '' })];
  const { state, questions } = interventionQuestions(batch, [...earlier, agent({ body: 'Noted.' })]);
  assert.deepEqual(Object.keys(questions), ['intent']);
  const question = questions.intent;
  assert.equal(question.type, 'choice');
  assert.ok(question.type === 'choice' && Object.keys(question.criteria).join() === 'none,expense,plan,nearby,decide,question');
  assert.ok(!state.includes('earlier 2\n') && state.includes('earlier 3'));
  assert.match(state, /Assistant: Noted\.\n\nNew messages:\nBen: I paid 3000 for the taxi\nChie: \[Image\]$/);
  assert.equal(interventionQuestions(batch).state, 'New messages:\nBen: I paid 3000 for the taxi\nChie: [Image]');
});

test('pickIntent applies the 0.8 confidence threshold and ignores none or unknown choices', () => {
  assert.equal(pickIntent({ type: 'choice', choice: 'expense', confidence: 0.8 }), 'expense');
  assert.equal(pickIntent({ type: 'choice', choice: 'nearby', confidence: 0.95 }), 'nearby');
  assert.equal(pickIntent({ type: 'choice', choice: 'decide', confidence: 0.9 }), 'decide');
  assert.equal(pickIntent({ type: 'choice', choice: 'plan', confidence: 0.79 }), null);
  assert.equal(pickIntent({ type: 'choice', choice: 'question' }), null);
  assert.equal(pickIntent({ type: 'choice', choice: 'none', confidence: 0.99 }), null);
  assert.equal(pickIntent({ type: 'choice', choice: 'toString', confidence: 0.99 }), null);
  assert.equal(pickIntent(undefined), null);
});

test('a weather notice shows in the transcript with whether the group switched', () => {
  assert.equal(groupMessageText(agent({ kind: 'weatherCard', body: 'Rain likely at 古宇利岛 around 14:00.', card: { kind: 'undefined', state: 'accepted', payload: null } })),
    '[Weather notice, accepted] Rain likely at 古宇利岛 around 14:00.');
});
